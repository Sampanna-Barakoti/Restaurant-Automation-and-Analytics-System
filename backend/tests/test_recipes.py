from decimal import Decimal

import pytest

from app.modules.inventory.models import Ingredient, StockBatch
from tests.conftest import bearer

API = "/api/v1"


@pytest.fixture
def admin_h(make_user, login):
    return bearer(login(make_user("admin")))


def ingredient(client, h, name, unit, min_level="0"):
    r = client.post(f"{API}/inventory/ingredients", json={"name": name, "base_unit": unit, "min_stock_level": min_level}, headers=h)
    assert r.status_code == 201, r.text
    return r.json()


@pytest.fixture
def burger(client, admin_h):
    cat = client.post(f"{API}/menu/categories", json={"name": "Burgers"}, headers=admin_h).json()
    item = client.post(f"{API}/menu/items", json={"category_id": cat["id"], "name": "Chicken Burger",
                                                   "price": "400.00", "is_vegetarian": False}, headers=admin_h).json()
    return {
        "item": item,
        "bun": ingredient(client, admin_h, "Burger bun", "pcs"),
        "cheese": ingredient(client, admin_h, "Cheese", "g"),
        "sauce": ingredient(client, admin_h, "Sauce", "ml"),
    }


def put_recipe(client, h, item_id, lines):
    return client.put(f"{API}/menu/items/{item_id}/recipe", json={"lines": lines}, headers=h)


# --- ingredients --------------------------------------------------------------------

def test_ingredient_base_unit_must_be_base(client, admin_h):
    r = client.post(f"{API}/inventory/ingredients", json={"name": "Rice", "base_unit": "kg"}, headers=admin_h)
    assert r.status_code == 400
    assert ingredient(client, admin_h, "Rice", "g")["current_stock"] == "0.000"
    assert client.post(f"{API}/inventory/ingredients", json={"name": "Rice", "base_unit": "g"}, headers=admin_h).status_code == 409


def test_ingredient_update_cannot_change_unit_or_stock(client, admin_h):
    ing = ingredient(client, admin_h, "Milk", "ml")
    r = client.patch(f"{API}/inventory/ingredients/{ing['id']}",
                     json={"base_unit": "g", "current_stock": "999", "min_stock_level": "500"}, headers=admin_h)
    assert r.status_code == 200
    body = r.json()
    assert body["base_unit"] == "ml" and body["current_stock"] == "0.000" and body["min_stock_level"] == "500.000"


def test_low_stock_flag(client, db, admin_h):
    ing = ingredient(client, admin_h, "Eggs", "pcs", min_level="12")
    listed = {i["id"]: i for i in client.get(f"{API}/inventory/ingredients", headers=admin_h).json()}
    assert listed[ing["id"]]["is_low_stock"] is True  # 0 <= 12
    db.get(Ingredient, ing["id"]).current_stock = Decimal(30)
    db.commit()
    low = client.get(f"{API}/inventory/ingredients?low_stock_only=true", headers=admin_h).json()
    assert ing["id"] not in [i["id"] for i in low]


@pytest.mark.parametrize("role,expected", [("kitchen", 200), ("waiter", 403)])
def test_ingredient_list_roles(client, make_user, login, role, expected):
    assert client.get(f"{API}/inventory/ingredients", headers=bearer(login(make_user(role)))).status_code == expected


def test_kitchen_cannot_create_ingredient(client, make_user, login):
    h = bearer(login(make_user("kitchen")))
    assert client.post(f"{API}/inventory/ingredients", json={"name": "X", "base_unit": "g"}, headers=h).status_code == 403


# --- recipes ------------------------------------------------------------------------

def test_recipe_converts_units_and_has_no_cost_without_purchases(client, admin_h, burger):
    r = put_recipe(client, admin_h, burger["item"]["id"], [
        {"ingredient_id": burger["bun"]["id"], "quantity": "1", "unit_code": "pcs"},
        {"ingredient_id": burger["cheese"]["id"], "quantity": "0.02", "unit_code": "kg"},
        {"ingredient_id": burger["sauce"]["id"], "quantity": "10", "unit_code": "ml"},
    ])
    assert r.status_code == 200, r.text
    lines = {l["ingredient_name"]: l for l in r.json()["lines"]}
    assert lines["Cheese"]["base_quantity"] == "20.000" and lines["Cheese"]["base_unit"] == "g"
    assert r.json()["estimated_cost"] is None  # never guessed


def test_recipe_cost_and_margin_from_latest_batch(client, db, admin_h, burger):
    put_recipe(client, admin_h, burger["item"]["id"], [
        {"ingredient_id": burger["bun"]["id"], "quantity": "1", "unit_code": "pcs"},
        {"ingredient_id": burger["cheese"]["id"], "quantity": "20", "unit_code": "g"},
    ])
    db.add_all([
        StockBatch(ingredient_id=burger["bun"]["id"], received_qty=10, remaining_qty=10, unit_cost=Decimal("30")),
        StockBatch(ingredient_id=burger["cheese"]["id"], received_qty=1000, remaining_qty=1000, unit_cost=Decimal("1.5")),
    ])
    db.commit()
    db.add(StockBatch(ingredient_id=burger["bun"]["id"], received_qty=10, remaining_qty=10, unit_cost=Decimal("40")))
    db.commit()  # newer batch price wins for estimates

    r = client.get(f"{API}/menu/items/{burger['item']['id']}/recipe", headers=admin_h).json()
    assert r["estimated_cost"] == "70.00"  # 1 x 40 + 20 x 1.5
    assert r["estimated_gross_profit"] == "330.00"
    assert r["estimated_margin_percent"] == "82.50"


def test_recipe_rejects_mixed_dimensions(client, admin_h, burger):
    r = put_recipe(client, admin_h, burger["item"]["id"],
                   [{"ingredient_id": burger["bun"]["id"], "quantity": "50", "unit_code": "g"}])
    assert r.status_code == 400 and "pcs" in r.json()["detail"]


@pytest.mark.parametrize("lines,code", [
    ([{"ingredient_id": 999999, "quantity": "1", "unit_code": "g"}], 400),
    ([{"ingredient_id": "BUN", "quantity": "0", "unit_code": "pcs"}], 422),
    ([{"ingredient_id": "BUN", "quantity": "1", "unit_code": "parsec"}], 400),
    ([{"ingredient_id": "BUN", "quantity": "1", "unit_code": "pcs"}] * 2, 400),
])
def test_recipe_validation(client, admin_h, burger, lines, code):
    lines = [{**l, "ingredient_id": burger["bun"]["id"] if l["ingredient_id"] == "BUN" else l["ingredient_id"]} for l in lines]
    assert put_recipe(client, admin_h, burger["item"]["id"], lines).status_code == code


def test_recipe_replace_and_clear(client, admin_h, burger):
    item_id = burger["item"]["id"]
    put_recipe(client, admin_h, item_id, [{"ingredient_id": burger["bun"]["id"], "quantity": "1", "unit_code": "pcs"}])
    # Same ingredient again with a new quantity must not collide on the primary key.
    r = put_recipe(client, admin_h, item_id, [{"ingredient_id": burger["bun"]["id"], "quantity": "2", "unit_code": "pcs"}])
    assert r.status_code == 200 and r.json()["lines"][0]["quantity"] == "2.000"
    r = put_recipe(client, admin_h, item_id, [])
    assert r.status_code == 200 and r.json()["lines"] == []


def test_inactive_ingredient_not_allowed_in_recipe(client, admin_h, burger):
    client.patch(f"{API}/inventory/ingredients/{burger['sauce']['id']}", json={"is_active": False}, headers=admin_h)
    r = put_recipe(client, admin_h, burger["item"]["id"],
                   [{"ingredient_id": burger["sauce"]["id"], "quantity": "5", "unit_code": "ml"}])
    assert r.status_code == 400


@pytest.mark.parametrize("role,get_code,put_code", [("kitchen", 200, 403), ("waiter", 403, 403)])
def test_recipe_roles(client, make_user, login, burger, role, get_code, put_code):
    h = bearer(login(make_user(role)))
    url = f"{API}/menu/items/{burger['item']['id']}/recipe"
    assert client.get(url, headers=h).status_code == get_code
    assert client.put(url, json={"lines": []}, headers=h).status_code == put_code


def test_units_listed(client, make_user, login):
    codes = [u["code"] for u in client.get(f"{API}/units", headers=bearer(login(make_user("waiter")))).json()]
    assert {"g", "kg", "ml", "l", "pcs", "dozen"} <= set(codes)
