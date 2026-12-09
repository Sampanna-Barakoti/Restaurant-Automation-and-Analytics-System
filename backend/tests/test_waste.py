from datetime import date, timedelta
from decimal import Decimal

from sqlalchemy import select

from app.modules.inventory.models import MovementType, StockBatch, StockMovement
from tests.test_stock_ledger import buy, kitchen, ledger_matches_cache, order, stock, stocked  # noqa: F401

API = "/api/v1"
TODAY = date.today()


def waste(client, k, h="cook", **body):
    return client.post(f"{API}/waste", json=body, headers=k[h])


def test_ingredient_waste_fefo_with_cost(client, db, kitchen):  # noqa: F811
    k = kitchen
    stocked(client, k)  # chicken: 200 g @0.70 (expires tomorrow), 1000 g @0.60
    r = waste(client, k, waste_type="ingredient", ingredient_id=k["chicken"]["id"], quantity="0.25", unit_code="kg",
              reason="spoiled", note="Fridge failed")
    assert r.status_code == 201, r.text
    w = r.json()
    # 200 g x 0.70 + 50 g x 0.60 = 170
    assert (w["item_name"], w["quantity"], w["unit"], w["cost"]) == ("Chicken", "0.250", "kg", "170.00")
    assert stock(client, k, "chicken") == "950.000"
    ledger_matches_cache(db)


def test_write_off_one_expired_batch(client, db, kitchen):  # noqa: F811
    k = kitchen
    buy(client, k, [{"ingredient_id": k["flour"]["id"], "quantity": "1", "unit_code": "kg", "unit_cost": "80",
                     "expiry_date": str(TODAY - timedelta(days=1))},
                    {"ingredient_id": k["flour"]["id"], "quantity": "2", "unit_code": "kg", "unit_cost": "90"}])
    expired = db.scalars(select(StockBatch).where(StockBatch.expiry_date.is_not(None))).one()
    body = dict(waste_type="ingredient", ingredient_id=k["flour"]["id"], batch_id=expired.id, unit_code="g",
                reason="expired")
    assert waste(client, k, quantity="1500", **body).status_code == 409  # more than the batch holds
    r = waste(client, k, quantity="1000", **body).json()
    assert r["cost"] == "80.00"
    db.refresh(expired)
    assert expired.remaining_qty == 0
    assert stock(client, k, "flour") == "2000.000"  # the other batch is untouched
    alerts = client.get(f"{API}/inventory/alerts", headers=k["cook"]).json()
    assert alerts["expiring"] == []
    ledger_matches_cache(db)


def test_food_waste_takes_the_recipe(client, db, kitchen):  # noqa: F811
    k = kitchen
    stocked(client, k)
    r = waste(client, k, waste_type="food", menu_item_id=k["momo"]["id"], quantity="2", reason="dropped")
    assert r.status_code == 201, r.text
    w = r.json()
    # 300 g chicken (200 x 0.70 + 100 x 0.60 = 200) + 200 g flour x 0.08 = 16
    assert (w["item_name"], w["unit"], w["cost"]) == ("Chicken Momo", "portions", "216.00")
    assert stock(client, k, "chicken") == "900.000" and stock(client, k, "flour") == "1800.000"
    moves = db.scalars(select(StockMovement).where(StockMovement.waste_record_id == w["id"])).all()
    assert {m.movement_type for m in moves} == {MovementType.WASTE}
    ledger_matches_cache(db)


def test_validation_and_roles(client, kitchen):  # noqa: F811
    k = kitchen
    stocked(client, k)
    momo, chicken = k["momo"]["id"], k["chicken"]["id"]
    bad = [
        dict(waste_type="food", menu_item_id=momo, quantity="1.5", reason="dropped"),  # whole portions
        dict(waste_type="food", menu_item_id=momo, quantity="1", reason="expired"),  # not a food reason
        dict(waste_type="ingredient", ingredient_id=chicken, quantity="1", reason="spoiled"),  # no unit
        dict(waste_type="ingredient", ingredient_id=chicken, quantity="1", unit_code="g",
             reason="cancelled_after_prep"),  # system-only reason
    ]
    for body in bad:
        assert waste(client, k, **body).status_code == 422, body
    assert waste(client, k, waste_type="ingredient", ingredient_id=chicken, quantity="5", unit_code="kg",
                 reason="spoiled").status_code == 409
    assert waste(client, k, waste_type="ingredient", ingredient_id=chicken, quantity="1", unit_code="pcs",
                 reason="spoiled").status_code == 400
    assert waste(client, k, "waiter", waste_type="food", menu_item_id=momo, quantity="1",
                 reason="dropped").status_code == 403
    assert waste(client, k, waste_type="food", menu_item_id=momo, quantity="9", reason="dropped").status_code == 409


def test_list_and_summary_include_cancelled_orders(client, kitchen):  # noqa: F811
    k = kitchen
    stocked(client, k)
    waste(client, k, waste_type="ingredient", ingredient_id=k["flour"]["id"], quantity="100", unit_code="g",
          reason="spoiled")
    waste(client, k, waste_type="food", menu_item_id=k["momo"]["id"], quantity="1", reason="overcooked")
    o = order(client, k).json()
    client.post(f"{API}/orders/{o['id']}/start", headers=k["cook"])
    client.post(f"{API}/orders/{o['id']}/cancel", json={"reason": "Guest left"}, headers=k["admin"])

    rows = client.get(f"{API}/waste", headers=k["admin"]).json()
    assert [r["reason"] for r in rows] == ["cancelled_after_prep", "overcooked", "spoiled"]
    assert rows[0]["order_item_id"] is not None
    assert [r["reason"] for r in client.get(f"{API}/waste?type=ingredient", headers=k["admin"]).json()] == ["spoiled"]

    s = client.get(f"{API}/waste/summary", headers=k["admin"]).json()
    # spoiled flour 100 g x 0.08 = 8; overcooked momo = 150 g chicken (0.70) + 100 g flour = 105 + 8 = 113;
    # cancelled momo = 50 g @0.70 + 100 g @0.60 + 100 g flour = 35 + 60 + 8 = 103
    assert (s["records"], s["total_cost"], s["food_cost"], s["ingredient_cost"]) == (3, "224.00", "216.00", "8.00")
    assert [(r["reason"], r["cost"]) for r in s["by_reason"]] == [
        ("overcooked", "113.00"), ("cancelled_after_prep", "103.00"), ("spoiled", "8.00")]
    assert s["top_items"][0] == {"waste_type": "food", "item_name": "Chicken Momo", "records": 2, "cost": "216.00"}
    yesterday = str(TODAY - timedelta(days=1))
    assert client.get(f"{API}/waste/summary?from={yesterday}&to={yesterday}",
                      headers=k["admin"]).json()["records"] == 0
