"""Market basket analysis on a fixture with known counts.

300 baskets: {Momo, Coke} x100, {Momo} x50, {Coke} x50, {Tea} x100.
  support(Momo) = support(Coke) = 150/300 = 0.5, support(both) = 100/300
  confidence(Momo -> Coke) = 100/150 = 2/3, lift = (2/3) / 0.5 = 4/3 (and the same the other way round).
Tea never appears with anything, so it gets no rule.
"""

import pytest
from sqlalchemy import select

from app.modules.menu.models import MenuCategory, MenuItem
from app.modules.ml.models import AssociationRule, MLModelRun, RunStatus
from app.modules.orders.models import Order, OrderItem, OrderSource, OrderStatus
from app.modules.tables.models import DiningSession, RestaurantTable, SessionStatus
from tests.conftest import bearer
from tests.test_customer_orders import setup as visit_setup  # noqa: F401  (fixture)

API = "/api/v1"


@pytest.fixture
def shop(db):
    cat = MenuCategory(name="Basket")
    db.add(cat)
    db.flush()
    dishes = {n: MenuItem(category_id=cat.id, name=n, price=100, is_vegetarian=True) for n in ("Momo", "Coke", "Tea")}
    db.add_all(dishes.values())
    table = RestaurantTable(number=99, qr_token="basket-test-token")
    db.add(table)
    db.flush()
    session = DiningSession(table_id=table.id, status=SessionStatus.CLOSED)
    db.add(session)
    db.flush()

    def baskets(spec: dict[tuple[str, ...], int], status=OrderStatus.COMPLETED):
        for names, n in spec.items():
            for _ in range(n):
                db.add(Order(session_id=session.id, source=OrderSource.WAITER, status=status,
                             items=[OrderItem(menu_item_id=dishes[d].id, quantity=1, unit_price=100) for d in names]))
        db.flush()

    return dishes, baskets


@pytest.fixture
def admin(client, make_user, login):
    return bearer(login(make_user("admin")))


def train(client, admin):
    r = client.post(f"{API}/ml/basket/train", headers=admin)
    assert r.status_code == 200, r.text
    return r.json()


def test_rules_match_hand_calculation(client, shop, admin):
    dishes, baskets = shop
    baskets({("Momo", "Coke"): 100, ("Momo",): 50, ("Coke",): 50, ("Tea",): 100})
    # Orders that are not completed never count, however many there are.
    baskets({("Tea", "Momo"): 500}, status=OrderStatus.CANCELLED)
    run = train(client, admin)
    assert run["status"] == "success" and run["is_active"] and run["data_source"] == "real"
    assert run["n_samples"] == 300 and run["metrics"]["multi_item_baskets"] == 100
    assert run["metrics"]["rules"] == 2

    out = client.get(f"{API}/ml/basket", headers=admin).json()
    assert out["run"]["id"] == run["id"]
    got = {(tuple(r["antecedents"]), tuple(r["consequents"])): r for r in out["rules"]}
    assert set(got) == {(("Momo",), ("Coke",)), (("Coke",), ("Momo",))}
    for r in got.values():
        assert r["support"] == pytest.approx(1 / 3)
        assert r["confidence"] == pytest.approx(2 / 3)
        assert r["lift"] == pytest.approx(4 / 3)


def test_not_enough_multi_dish_orders_gives_no_rules(client, db, shop, admin):
    dishes, baskets = shop
    baskets({("Momo", "Coke"): 99, ("Tea",): 400})
    run = train(client, admin)
    assert run["status"] == "insufficient_data" and not run["is_active"]
    assert "found 99" in run["notes"]
    assert db.scalars(select(AssociationRule)).first() is None
    out = client.get(f"{API}/ml/basket", headers=admin).json()
    assert out["run"] is None and out["rules"] == [] and out["last_attempt"]["status"] == "insufficient_data"


def test_retraining_replaces_the_active_run_and_a_thin_rerun_keeps_it(client, db, shop, admin):
    dishes, baskets = shop
    baskets({("Momo", "Coke"): 100, ("Momo",): 50})
    first = train(client, admin)
    second = train(client, admin)
    active = db.scalars(select(MLModelRun).where(MLModelRun.is_active)).all()
    assert [r.id for r in active] == [second["id"]] and second["id"] != first["id"]
    # Orders removed (e.g. a fresh database): the failed attempt must not wipe the working model.
    db.query(OrderItem).delete()
    db.query(Order).delete()
    thin = train(client, admin)
    assert thin["status"] == RunStatus.INSUFFICIENT_DATA
    assert [r.id for r in db.scalars(select(MLModelRun).where(MLModelRun.is_active))] == [second["id"]]


def test_recommendations(client, db, shop, admin, make_user, login):
    dishes, baskets = shop
    baskets({("Momo", "Coke"): 100, ("Momo",): 50, ("Coke",): 50, ("Tea",): 100})
    waiter = bearer(login(make_user("waiter")))
    url = f"{API}/recommendations"
    assert client.get(url, params={"items": dishes["Momo"].id}, headers=waiter).json() == []  # nothing trained yet
    train(client, admin)

    rec = client.get(url, params={"items": dishes["Momo"].id}, headers=waiter).json()
    assert [(r["name"], r["because"], r["price"]) for r in rec] == [("Coke", ["Momo"], "100.00")]
    assert rec[0]["lift"] == pytest.approx(4 / 3)
    # Already in the cart, or nothing to go on: no suggestions. Never the dish itself.
    both = [dishes["Momo"].id, dishes["Coke"].id]
    assert client.get(url, params={"items": both}, headers=waiter).json() == []
    assert client.get(url, params={"items": dishes["Tea"].id}, headers=waiter).json() == []
    assert client.get(url, headers=waiter).json() == []
    # A sold-out dish is not suggested.
    dishes["Coke"].is_available = False
    db.flush()
    assert client.get(url, params={"items": dishes["Momo"].id}, headers=waiter).json() == []


def test_access(client, shop, admin, make_user, login):
    waiter = bearer(login(make_user("waiter")))
    assert client.post(f"{API}/ml/basket/train", headers=waiter).status_code == 403
    assert client.get(f"{API}/ml/basket", headers=waiter).status_code == 403
    assert client.post(f"{API}/ml/basket/train").status_code == 401
    assert client.get(f"{API}/recommendations").status_code == 401
    assert client.get(f"{API}/customer/recommendations").status_code == 401


def test_customer_phone_gets_suggestions_for_its_cart(client, db, shop, admin, visit_setup):  # noqa: F811
    dishes, baskets = shop
    baskets({("Momo", "Coke"): 100, ("Momo",): 50, ("Coke",): 50, ("Tea",): 100})
    train(client, admin)
    phone = visit_setup["t1"]
    r = client.get(f"{API}/customer/recommendations", params={"items": dishes["Momo"].id}, headers=phone)
    assert r.status_code == 200 and [x["name"] for x in r.json()] == ["Coke"]
    # A staff token is not a table visit.
    assert client.get(f"{API}/customer/recommendations", headers=admin).status_code in (401, 403)
