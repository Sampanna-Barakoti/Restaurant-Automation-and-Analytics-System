"""Analytics calculations on a known fixture (docs/PLAN.md phase 5).

Stock: chicken 200 g @0.70 (expires first) + 1000 g @0.60; flour 2000 g @0.08. Momo = 150 g chicken + 100 g flour.
  Order A (paid): 2 x Chicken Momo (250) + 1 x Lassi (120, veg, no recipe)  placed 1 Mar 23:45 Kathmandu
      cost: chicken 200 x 0.70 + 100 x 0.60 = 200, flour 200 x 0.08 = 16  -> 216
  Order B (paid): 1 x Chicken Momo                                          placed 2 Mar 00:15 Kathmandu
      cost: chicken 150 x 0.60 = 90, flour 100 x 0.08 = 8                 -> 98
  Order C (accepted, never paid)                                           -> ignored
  Waste: 100 g chicken spoiled @0.60 = 60, on 2 Mar. Discount on A's bill: 20.
"""

from datetime import datetime, timezone

import pytest
from sqlalchemy import update

from app.modules.billing.models import Bill
from app.modules.inventory.models import MovementType, StockMovement
from app.modules.orders.models import Order
from app.modules.waste.models import WasteRecord
from tests.test_stock_ledger import kitchen, order, stocked  # noqa: F401

API = "/api/v1"
UTC = timezone.utc
A_AT = datetime(2026, 3, 1, 18, 0, tzinfo=UTC)  # 23:45 on 1 Mar in Kathmandu (+05:45)
B_AT = datetime(2026, 3, 1, 18, 30, tzinfo=UTC)  # 00:15 on 2 Mar in Kathmandu
LATER = datetime(2026, 3, 2, 6, 0, tzinfo=UTC)


def _serve_and_pay(client, k, o, discount=None):
    for step, h in (("start", "cook"), ("ready", "cook"), ("served", "waiter")):
        assert client.post(f"{API}/orders/{o['id']}/{step}", headers=k[h]).status_code == 200
    bill = client.post(f"{API}/sessions/{o['session_id']}/bill", headers=k["waiter"]).json()
    if discount:
        bill = client.post(f"{API}/bills/{bill['id']}/discount", json={"amount": discount, "reason": "Regular"},
                           headers=k["admin"]).json()
    r = client.post(f"{API}/bills/{bill['id']}/payments", json={"method": "cash", "amount": bill["total"]},
                    headers=k["waiter"])
    assert r.status_code == 200, r.text
    return bill


@pytest.fixture
def sold(client, db, kitchen):  # noqa: F811
    k = kitchen
    stocked(client, k)
    drinks = client.post(f"{API}/menu/categories", json={"name": "Drinks"}, headers=k["admin"]).json()
    lassi = client.post(f"{API}/menu/items", json={"category_id": drinks["id"], "name": "Lassi", "price": "120.00",
                                                   "is_vegetarian": True}, headers=k["admin"]).json()
    r = client.post(f"{API}/orders", json={"table_id": k["table_id"], "items": [
        {"menu_item_id": k["momo"]["id"], "quantity": 2}, {"menu_item_id": lassi["id"], "quantity": 1}]},
        headers=k["waiter"])
    a = r.json()
    bill_a = _serve_and_pay(client, k, a, discount="20")
    b = order(client, k).json()
    _serve_and_pay(client, k, b)
    c = order(client, k).json()
    r = client.post(f"{API}/waste", json={"waste_type": "ingredient", "ingredient_id": k["chicken"]["id"],
                                          "quantity": "100", "unit_code": "g", "reason": "spoiled"}, headers=k["cook"])
    assert r.status_code == 201, r.text

    # Move everything onto known dates.
    for oid, at in ((a["id"], A_AT), (b["id"], B_AT), (c["id"], A_AT)):
        db.execute(update(Order).where(Order.id == oid).values(created_at=at))
    db.execute(update(Bill).where(Bill.id == bill_a["id"]).values(generated_at=A_AT))
    db.execute(update(Bill).where(Bill.id != bill_a["id"]).values(generated_at=LATER))
    db.execute(update(WasteRecord).values(recorded_at=LATER))
    db.execute(update(StockMovement).where(StockMovement.movement_type == MovementType.WASTE).values(created_at=LATER))
    db.flush()
    return {**k, "drinks": drinks, "lassi": lassi}


def get(client, k, path, **params):
    r = client.get(f"{API}/analytics/{path}", params=params, headers=k["admin"])
    assert r.status_code == 200, r.text
    return r.json()


def test_summary(client, sold):
    s = get(client, sold, "summary", **{"from": "2026-03-01", "to": "2026-03-02"})
    assert s == {
        "orders": 2, "items_sold": 4, "revenue": "870.00", "ingredient_cost": "314.00", "gross_profit": "556.00",
        "gross_margin_pct": "63.91", "avg_order_value": "435.00",
        "veg": {"items": 1, "revenue": "120.00"}, "non_veg": {"items": 3, "revenue": "750.00"},
        "uncosted_lines": 1, "discounts": "20.00", "refunds": "0.00", "waste_cost": "60.00",
    }


def test_days_split_at_kathmandu_midnight(client, sold):
    s = get(client, sold, "summary", **{"from": "2026-03-01", "to": "2026-03-01"})
    assert (s["orders"], s["revenue"], s["ingredient_cost"], s["gross_profit"]) == (1, "620.00", "216.00", "404.00")
    assert (s["discounts"], s["waste_cost"]) == ("20.00", "0.00")
    empty = get(client, sold, "summary", **{"from": "2026-02-01", "to": "2026-02-28"})
    assert (empty["orders"], empty["revenue"], empty["gross_margin_pct"], empty["avg_order_value"]) == (
        0, "0.00", None, None)


def test_trend_fills_every_period(client, sold):
    days = get(client, sold, "trend", **{"from": "2026-02-28", "to": "2026-03-03"})
    assert [(p["period"], p["orders"], p["revenue"], p["ingredient_cost"], p["gross_profit"], p["waste_cost"])
            for p in days] == [
        ("2026-02-28", 0, "0.00", "0.00", "0.00", "0.00"),
        ("2026-03-01", 1, "620.00", "216.00", "404.00", "0.00"),
        ("2026-03-02", 1, "250.00", "98.00", "152.00", "60.00"),
        ("2026-03-03", 0, "0.00", "0.00", "0.00", "0.00"),
    ]
    # 1 Mar 2026 is a Sunday: it ends the week starting Mon 23 Feb; 2 Mar starts the next.
    weeks = get(client, sold, "trend", granularity="week", **{"from": "2026-03-01", "to": "2026-03-02"})
    assert [(p["period"], p["revenue"]) for p in weeks] == [("2026-02-23", "620.00"), ("2026-03-02", "250.00")]
    months = get(client, sold, "trend", granularity="month", **{"from": "2026-02-15", "to": "2026-04-01"})
    assert [(p["period"], p["items_sold"]) for p in months] == [("2026-02-01", 0), ("2026-03-01", 4), ("2026-04-01", 0)]


def test_items_ranked_with_profit(client, sold):
    rows = get(client, sold, "items", **{"from": "2026-03-01", "to": "2026-03-02"})
    assert [(r["name"], r["category_name"], r["is_vegetarian"], r["quantity"], r["orders"], r["revenue"],
             r["ingredient_cost"], r["gross_profit"], r["uncosted_lines"]) for r in rows] == [
        ("Chicken Momo", "Momo", False, 3, 2, "750.00", "314.00", "436.00", 0),
        ("Lassi", "Drinks", True, 1, 1, "120.00", "0.00", "120.00", 1),
    ]
    # A dish nobody ordered in range still appears, at the bottom.
    rows = get(client, sold, "items", **{"from": "2026-02-01", "to": "2026-02-02"})
    assert {(r["name"], r["quantity"]) for r in rows} == {("Chicken Momo", 0), ("Lassi", 0)}


def test_category_and_item_filters(client, sold):
    period = {"from": "2026-03-01", "to": "2026-03-02"}
    drinks = get(client, sold, "summary", category=sold["drinks"]["id"], **period)
    assert (drinks["orders"], drinks["revenue"], drinks["veg"]["items"], drinks["non_veg"]["items"]) == (
        1, "120.00", 1, 0)
    momo = get(client, sold, "summary", item=sold["momo"]["id"], **period)
    assert (momo["orders"], momo["items_sold"], momo["revenue"], momo["gross_profit"]) == (2, 3, "750.00", "436.00")
    assert [r["name"] for r in get(client, sold, "items", category=sold["drinks"]["id"], **period)] == ["Lassi"]
    cats = get(client, sold, "categories", **period)
    assert [(c["category_name"], c["quantity"], c["veg_quantity"], c["revenue"], c["gross_profit"]) for c in cats] == [
        ("Momo", 3, 0, "750.00", "436.00"), ("Drinks", 1, 1, "120.00", "120.00")]


def test_ingredient_usage_and_waste(client, sold):
    rows = {r["name"]: r for r in get(client, sold, "ingredients", **{"from": "2026-03-01", "to": "2026-03-02"})}
    chicken, flour = rows["Chicken"], rows["Flour"]
    assert (chicken["used_qty"], chicken["used_cost"], chicken["wasted_qty"], chicken["wasted_cost"]) == (
        "450.000", "290.00", "100.000", "60.00")
    assert chicken["current_stock"] == "650.000"  # 1200 bought - 450 used - 100 wasted (C was never cooked)
    assert (flour["used_qty"], flour["used_cost"], flour["wasted_qty"]) == ("300.000", "24.00", "0.000")


def test_admin_only_and_range_checks(client, sold):
    assert client.get(f"{API}/analytics/summary", headers=sold["waiter"]).status_code == 403
    assert client.get(f"{API}/analytics/summary").status_code == 401
    bad = client.get(f"{API}/analytics/summary", params={"from": "2026-03-02", "to": "2026-03-01"},
                     headers=sold["admin"])
    assert bad.status_code == 400
    assert client.get(f"{API}/analytics/trend", params={"granularity": "hour"}, headers=sold["admin"]).status_code == 422
