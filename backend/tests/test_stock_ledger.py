"""Ledger tests (docs/PLAN.md section 5): purchase, FEFO deduction at Start cooking, no double
deduction, cancel before/after cooking, short stock, adjustments, and SUM(movements) == stock."""

from datetime import date, timedelta
from decimal import Decimal

import pytest
from sqlalchemy import func, select

from app.modules.inventory.models import Ingredient, MovementType, StockBatch, StockMovement
from app.modules.waste.models import WasteReason, WasteRecord
from tests.conftest import bearer

API = "/api/v1"
D = Decimal
TODAY = date.today()


def ledger_matches_cache(db):
    """The invariant: every ingredient's cached stock equals the sum of its ledger rows,
    and equals what its batches still hold."""
    db.expire_all()
    for ing in db.scalars(select(Ingredient)):
        moved = db.scalar(select(func.coalesce(func.sum(StockMovement.quantity), 0))
                          .where(StockMovement.ingredient_id == ing.id))
        held = db.scalar(select(func.coalesce(func.sum(StockBatch.remaining_qty), 0))
                         .where(StockBatch.ingredient_id == ing.id))
        assert ing.current_stock == moved == held, ing.name


@pytest.fixture
def kitchen(client, db, make_user, login):
    admin = bearer(login(make_user("admin")))
    waiter = bearer(login(make_user("waiter")))
    cook = bearer(login(make_user("kitchen")))

    def ingredient(name, unit, min_level="0"):
        return client.post(f"{API}/inventory/ingredients",
                           json={"name": name, "base_unit": unit, "min_stock_level": min_level}, headers=admin).json()

    chicken, flour = ingredient("Chicken", "g", "300"), ingredient("Flour", "g")
    cat = client.post(f"{API}/menu/categories", json={"name": "Momo"}, headers=admin).json()
    momo = client.post(f"{API}/menu/items", json={"category_id": cat["id"], "name": "Chicken Momo",
                                                  "price": "250.00", "is_vegetarian": False}, headers=admin).json()
    r = client.put(f"{API}/menu/items/{momo['id']}/recipe", json={"lines": [
        {"ingredient_id": chicken["id"], "quantity": "150", "unit_code": "g"},
        {"ingredient_id": flour["id"], "quantity": "0.1", "unit_code": "kg"},
    ]}, headers=admin)
    assert r.status_code == 200, r.text
    supplier = client.post(f"{API}/suppliers", json={"name": "Valley Meats"}, headers=admin).json()
    client.post(f"{API}/tables", json={"number": 1}, headers=admin)
    table_id = client.get(f"{API}/tables", headers=admin).json()[0]["id"]
    return {"admin": admin, "waiter": waiter, "cook": cook, "chicken": chicken, "flour": flour, "momo": momo,
            "supplier": supplier, "table_id": table_id}


def buy(client, k, lines, receive=True):
    r = client.post(f"{API}/purchase-orders", json={"supplier_id": k["supplier"]["id"], "items": lines},
                    headers=k["admin"])
    assert r.status_code == 201, r.text
    po = r.json()
    if receive:
        r = client.post(f"{API}/purchase-orders/{po['id']}/receive", headers=k["admin"])
        assert r.status_code == 200, r.text
        po = r.json()
    return po


def stock(client, k, key):
    rows = client.get(f"{API}/inventory/ingredients", headers=k["admin"]).json()
    return next(i["current_stock"] for i in rows if i["id"] == k[key]["id"])


def order(client, k, qty=1):
    """Waiter order: goes straight to ACCEPTED, ready to cook."""
    return client.post(f"{API}/orders", json={"table_id": k["table_id"],
                                              "items": [{"menu_item_id": k["momo"]["id"], "quantity": qty}]},
                       headers=k["waiter"])


def stocked(client, k):
    """Two chicken batches: the one expiring sooner (and dearer) must be used first."""
    buy(client, k, [
        {"ingredient_id": k["chicken"]["id"], "quantity": "1", "unit_code": "kg", "unit_cost": "600",
         "expiry_date": str(TODAY + timedelta(days=5))},
        {"ingredient_id": k["chicken"]["id"], "quantity": "0.2", "unit_code": "kg", "unit_cost": "700",
         "expiry_date": str(TODAY + timedelta(days=1))},
        {"ingredient_id": k["flour"]["id"], "quantity": "2", "unit_code": "kg", "unit_cost": "80"},
    ])


def test_purchase_converts_units_and_costs(client, db, kitchen):
    k = kitchen
    po = buy(client, k, [{"ingredient_id": k["chicken"]["id"], "quantity": "2.5", "unit_code": "kg",
                          "unit_cost": "600", "expiry_date": str(TODAY + timedelta(days=4))}], receive=False)
    assert po["status"] == "draft" and po["total"] == "1500.00"
    assert stock(client, k, "chicken") == "0.000"
    po = client.post(f"{API}/purchase-orders/{po['id']}/receive", headers=k["admin"]).json()
    assert po["status"] == "received"
    assert stock(client, k, "chicken") == "2500.000"
    batch = client.get(f"{API}/inventory/batches?ingredient_id={k['chicken']['id']}", headers=k["admin"]).json()[0]
    assert batch["unit_cost"] == "0.6000"  # Rs 600/kg = Rs 0.60/g
    # Receiving twice is refused; so is a mismatched unit.
    assert client.post(f"{API}/purchase-orders/{po['id']}/receive", headers=k["admin"]).status_code == 409
    r = client.post(f"{API}/purchase-orders", json={"supplier_id": k["supplier"]["id"], "items": [
        {"ingredient_id": k["chicken"]["id"], "quantity": "3", "unit_code": "pcs", "unit_cost": "1"}]},
        headers=k["admin"])
    assert r.status_code == 400
    ledger_matches_cache(db)


def test_ordering_is_refused_when_stock_is_clearly_short(client, kitchen):
    k = kitchen
    r = order(client, k)
    assert r.status_code == 409 and "Not enough stock for: Chicken Momo" in r.json()["detail"]
    stocked(client, k)
    assert order(client, k, qty=8).status_code == 201  # 8 x 150 g = 1200 g, exactly what we have
    assert order(client, k, qty=9).status_code == 409


def test_start_cooking_deducts_fefo_once(client, db, kitchen):
    k = kitchen
    stocked(client, k)
    o = order(client, k, qty=2).json()  # needs 300 g chicken, 200 g flour
    assert stock(client, k, "chicken") == "1200.000"  # ordering takes nothing

    r = client.post(f"{API}/orders/{o['id']}/start", headers=k["cook"])
    assert r.status_code == 200, r.text
    assert stock(client, k, "chicken") == "900.000"
    assert stock(client, k, "flour") == "1800.000"

    used = db.execute(select(StockMovement.quantity, StockMovement.unit_cost, StockBatch.expiry_date)
                      .join(StockBatch, StockBatch.id == StockMovement.batch_id)
                      .where(StockMovement.movement_type == MovementType.CONSUMPTION,
                             StockMovement.ingredient_id == k["chicken"]["id"])
                      .order_by(StockBatch.expiry_date)).all()
    # FEFO: all 200 g of the batch expiring tomorrow (Rs 0.70/g), then 100 g of the later one.
    assert [(q, c) for q, c, _ in used] == [(D("-200.000"), D("0.7000")), (D("-100.000"), D("0.6000"))]

    # Double tap: the second start is refused by the state machine and nothing moves twice.
    assert client.post(f"{API}/orders/{o['id']}/start", headers=k["cook"]).status_code == 409
    assert stock(client, k, "chicken") == "900.000"
    ledger_matches_cache(db)


def test_start_cooking_blocked_when_stock_ran_out(client, db, kitchen):
    k = kitchen
    stocked(client, k)
    a = order(client, k, qty=5).json()  # 750 g
    b = order(client, k, qty=5).json()  # another 750 g: each fits alone, not both
    assert client.post(f"{API}/orders/{a['id']}/start", headers=k["cook"]).status_code == 200
    r = client.post(f"{API}/orders/{b['id']}/start", headers=k["cook"])
    assert r.status_code == 409
    assert "Chicken (need 750 g, have 450 g)" in r.json()["detail"]
    db.expire_all()
    assert client.get(f"{API}/orders/{b['id']}", headers=k["cook"]).json()["status"] == "accepted"
    ledger_matches_cache(db)


def test_cancel_before_cooking_moves_nothing(client, db, kitchen):
    k = kitchen
    stocked(client, k)
    o = order(client, k).json()
    client.post(f"{API}/orders/{o['id']}/cancel", json={"reason": "Guest left"}, headers=k["waiter"])
    assert stock(client, k, "chicken") == "1200.000"
    assert db.scalar(select(func.count()).select_from(WasteRecord)) == 0


def test_cancel_after_cooking_books_waste_not_stock(client, db, kitchen):
    k = kitchen
    stocked(client, k)
    o = order(client, k, qty=2).json()
    client.post(f"{API}/orders/{o['id']}/start", headers=k["cook"])
    # Only an admin may cancel once cooking started.
    assert client.post(f"{API}/orders/{o['id']}/cancel", json={"reason": "x"}, headers=k["waiter"]).status_code == 403
    r = client.post(f"{API}/orders/{o['id']}/cancel", json={"reason": "Wrong table"}, headers=k["admin"])
    assert r.status_code == 200, r.text
    assert stock(client, k, "chicken") == "900.000"  # food was cooked: not restored

    waste = db.scalars(select(WasteRecord)).one()
    assert waste.reason == WasteReason.CANCELLED_AFTER_PREP and waste.quantity == 2
    assert waste.cost == D("216.00")  # chicken 200 g x 0.70 + 100 g x 0.60 = 200; flour 200 g x 0.08 = 16
    kinds = db.execute(select(StockMovement.movement_type, func.sum(StockMovement.quantity))
                       .group_by(StockMovement.movement_type)).all()
    by_kind = dict(kinds)
    assert by_kind[MovementType.REVERSAL] == -by_kind[MovementType.CONSUMPTION]
    assert by_kind[MovementType.WASTE] == by_kind[MovementType.CONSUMPTION]
    ledger_matches_cache(db)


def test_adjustments_and_alerts(client, db, kitchen):
    k = kitchen
    stocked(client, k)
    url = f"{API}/inventory/adjustments"
    body = {"ingredient_id": k["chicken"]["id"], "unit_code": "g", "reason": "stock_count"}
    # Count found 1000 g missing -> 200 g left, below the 300 g minimum.
    r = client.post(url, json={**body, "quantity": "-1000", "note": "Monthly count"}, headers=k["admin"])
    assert r.status_code == 201 and r.json()["current_stock"] == "200.000"
    assert client.post(url, json={**body, "quantity": "-500"}, headers=k["admin"]).status_code == 409
    assert client.post(url, json={**body, "quantity": "-1"}, headers=k["cook"]).status_code == 403
    alerts = client.get(f"{API}/inventory/alerts", headers=k["cook"]).json()
    assert [i["name"] for i in alerts["low_stock"]] == ["Chicken"]
    # The batch expiring tomorrow was used first by the adjustment (FEFO), so nothing chicken expires soon.
    assert [b["ingredient_name"] for b in alerts["expiring"]] == []
    # Found 0.5 kg extra: a new batch at the latest purchase price.
    r = client.post(url, json={**body, "quantity": "0.5", "unit_code": "kg"}, headers=k["admin"])
    assert r.json()["current_stock"] == "700.000"
    ledger = client.get(f"{API}/inventory/movements?ingredient_id={k['chicken']['id']}", headers=k["admin"]).json()
    assert ledger[0]["movement_type"] == "adjustment" and ledger[0]["quantity"] == "500.000"
    assert any(m["note"] == "Monthly count" for m in ledger)
    ledger_matches_cache(db)


def test_purchase_order_lifecycle(client, kitchen):
    k = kitchen
    po = buy(client, k, [{"ingredient_id": k["flour"]["id"], "quantity": "5", "unit_code": "kg", "unit_cost": "80"}],
             receive=False)
    url = f"{API}/purchase-orders/{po['id']}"
    assert client.patch(url, json={"status": "received"}, headers=k["admin"]).status_code == 409
    r = client.patch(url, json={"status": "ordered", "items": [
        {"ingredient_id": k["flour"]["id"], "quantity": "10", "unit_code": "kg", "unit_cost": "75"}]},
        headers=k["admin"]).json()
    assert r["status"] == "ordered" and r["total"] == "750.00"
    assert client.patch(url, json={"status": "cancelled"}, headers=k["admin"]).json()["status"] == "cancelled"
    assert client.post(f"{url}/receive", headers=k["admin"]).status_code == 409
    assert client.get(f"{API}/purchase-orders?status=cancelled", headers=k["admin"]).json()[0]["id"] == po["id"]
    assert client.get(f"{API}/suppliers", headers=k["waiter"]).status_code == 403
    assert client.post(f"{API}/suppliers", json={"name": "Valley Meats"}, headers=k["admin"]).status_code == 409
