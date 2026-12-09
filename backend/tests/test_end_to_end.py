"""One whole evening through the public API, the way the apps use it, checking that the modules agree.

A customer scans the table QR, orders, the waiter accepts, the kitchen cooks (stock leaves the shelf),
the waiter serves, the admin gives a discount, the bill is paid in two parts, the visit closes, and the
admin's analytics and ML endpoints then describe exactly that evening. Live WebSocket feeds run throughout.
Reject and cancel are walked too, to prove they leave no trace in stock or sales."""

from sqlalchemy import select

from app.core import clock
from app.modules.tables.models import RestaurantTable
from tests.conftest import bearer
from tests.test_stock_ledger import kitchen, ledger_matches_cache, stock, stocked  # noqa: F401  (fixtures)

API = "/api/v1"


def auth(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


def events_until(ws, kind: str, limit: int = 30, **fields) -> list[dict]:
    """Everything the socket delivers up to and including the first event of `kind` whose bill has `fields`."""
    seen = []
    for _ in range(limit):
        seen.append(ws.receive_json())
        e = seen[-1]
        if e["type"] == kind and all(e["bill"][f] == v for f, v in fields.items()):
            return seen
    raise AssertionError(f"no {kind} {fields} within {limit} events: {[e['type'] for e in seen]}")


def statuses(ws, count: int) -> list[str]:
    return [ws.receive_json()["order"]["status"] for _ in range(count)]


def test_a_full_evening(client, db, kitchen):  # noqa: F811
    k = kitchen
    admin, waiter, cook = k["admin"], k["waiter"], k["cook"]
    stocked(client, k)  # chicken 200 g @ 0.70 + 1000 g @ 0.60, flour 2000 g @ 0.08
    drinks = client.post(f"{API}/menu/categories", json={"name": "Drinks"}, headers=admin).json()
    lassi = client.post(f"{API}/menu/items", json={"category_id": drinks["id"], "name": "Lassi", "price": "120.00",
                                                   "is_vegetarian": True}, headers=admin).json()
    momo = k["momo"]["id"]

    # 1. The customer scans the table's QR code. The menu is public; no account is needed.
    qr = db.scalars(select(RestaurantTable.qr_token)).one()
    visit = client.post(f"{API}/public/tables/{qr}/session").json()
    guest = auth(visit["access_token"])
    menu = client.get(f"{API}/menu/items").json()
    assert {"Chicken Momo", "Lassi"} <= {m["name"] for m in menu}
    assert client.get(f"{API}/customer/session", headers=guest).json()["table_number"] == 1

    with (
        client.websocket_connect(f"{API}/ws?token={waiter['Authorization'].split()[1]}") as waiter_ws,
        client.websocket_connect(f"{API}/ws?token={visit['access_token']}") as guest_ws,
    ):
        # 2. The customer orders 2 Chicken Momo and a Lassi. The waiter's screen and the phone both hear of it.
        placed = client.post(f"{API}/customer/orders", headers=guest, json={"items": [
            {"menu_item_id": momo, "quantity": 2}, {"menu_item_id": lassi["id"], "quantity": 1}]})
        assert placed.status_code == 201, placed.text
        first = placed.json()
        assert (first["status"], first["subtotal"]) == ("pending", "620.00")
        assert waiter_ws.receive_json()["order"]["id"] == first["id"]
        assert guest_ws.receive_json()["order"]["status"] == "pending"

        # 3. Nothing has been cooked yet, so nothing has left the shelf.
        assert stock(client, k, "chicken") == "1200.000"

        # 4. Accept, cook, ready, serve. Stock leaves the shelf at "start", first-expiring batch first.
        assert client.post(f"{API}/orders/{first['id']}/accept", headers=waiter).status_code == 200
        assert stock(client, k, "chicken") == "1200.000"
        assert client.post(f"{API}/orders/{first['id']}/start", headers=cook).status_code == 200
        assert (stock(client, k, "chicken"), stock(client, k, "flour")) == ("900.000", "1800.000")
        assert client.post(f"{API}/orders/{first['id']}/ready", headers=cook).status_code == 200
        assert client.post(f"{API}/orders/{first['id']}/served", headers=waiter).status_code == 200
        assert statuses(guest_ws, 4) == ["accepted", "preparing", "ready", "served"]
        assert statuses(waiter_ws, 4) == ["accepted", "preparing", "ready", "served"]
        assert client.get(f"{API}/customer/orders", headers=guest).json()[0]["status"] == "served"
        ledger_matches_cache(db)

        # 5. A second order is rejected, a third cancelled by the customer. Neither touches stock or sales.
        second = client.post(f"{API}/customer/orders", headers=guest,
                             json={"items": [{"menu_item_id": momo, "quantity": 1}]}).json()
        assert client.post(f"{API}/orders/{second['id']}/reject", json={"reason": "Out of mint chutney"},
                           headers=waiter).status_code == 200
        third = client.post(f"{API}/customer/orders", headers=guest,
                            json={"items": [{"menu_item_id": momo, "quantity": 1}]}).json()
        assert client.post(f"{API}/customer/orders/{third['id']}/cancel", json={"reason": "Changed my mind"},
                           headers=guest).status_code == 200
        mine = {o["id"]: o for o in client.get(f"{API}/customer/orders", headers=guest).json()}
        assert (mine[second["id"]]["status"], mine[third["id"]]["status"]) == ("rejected", "cancelled")
        assert mine[second["id"]]["status_reason"] == "Out of mint chutney"
        assert stock(client, k, "chicken") == "900.000"

        # 6. The bill: 620.00 + 10% service charge + 13% VAT, and the customer sees the same figures.
        bill = client.post(f"{API}/sessions/{first['session_id']}/bill", headers=waiter).json()
        assert (bill["subtotal"], bill["service_charge"], bill["tax_amount"], bill["total"]) == (
            "620.00", "62.00", "88.66", "770.66")
        assert client.get(f"{API}/customer/bill", headers=guest).json()["total"] == "770.66"
        # Only the admin can give a discount.
        body = {"amount": "20", "reason": "Regular guest"}
        assert client.post(f"{API}/bills/{bill['id']}/discount", json=body, headers=waiter).status_code == 403
        bill = client.post(f"{API}/bills/{bill['id']}/discount", json=body, headers=admin).json()
        assert (bill["service_charge"], bill["tax_amount"], bill["total"]) == ("60.00", "85.80", "745.80")

        # 7. Paid in two parts. The visit closes, orders complete and the table goes to cleaning.
        part = client.post(f"{API}/bills/{bill['id']}/payments", json={"method": "cash", "amount": "300.00"},
                           headers=waiter).json()
        assert (part["status"], part["due"]) == ("partially_paid", "445.80")
        done = client.post(f"{API}/bills/{bill['id']}/payments", json={"method": "card", "amount": "445.80"},
                           headers=waiter).json()
        assert (done["status"], done["due"], done["paid"]) == ("paid", "0.00", "745.80")
        # Both the waiter's screen and the customer's phone are told the bill is paid.
        assert events_until(waiter_ws, "bill.updated", status="paid")[-1]["bill"]["total"] == "745.80"
        assert events_until(guest_ws, "bill.updated", status="paid")

    table = client.get(f"{API}/tables", headers=waiter).json()[0]
    assert table["status"] == "cleaning"
    # The visit is over: the old QR session no longer works until the QR is scanned again.
    assert client.get(f"{API}/customer/orders", headers=guest).status_code == 401
    assert client.get(f"{API}/orders/{first['id']}", headers=waiter).json()["status"] == "completed"

    # 8. The kitchen writes off 100 g of spoiled chicken.
    r = client.post(f"{API}/waste", json={"waste_type": "ingredient", "ingredient_id": k["chicken"]["id"],
                                          "quantity": "100", "unit_code": "g", "reason": "spoiled"}, headers=cook)
    assert r.status_code == 201, r.text
    ledger_matches_cache(db)

    # 9. Analytics describe exactly this evening: one paid order. The rejected and cancelled ones are absent.
    today = str(clock.today())
    span = {"from": today, "to": today}
    s = client.get(f"{API}/analytics/summary", params=span, headers=admin).json()
    assert (s["orders"], s["items_sold"], s["revenue"]) == (1, 3, "620.00")
    # Cost is what was actually taken: chicken 200 g @0.70 + 100 g @0.60 = 200, flour 200 g @0.08 = 16.
    assert (s["ingredient_cost"], s["gross_profit"], s["gross_margin_pct"]) == ("216.00", "404.00", "65.16")
    assert (s["discounts"], s["refunds"], s["waste_cost"]) == ("20.00", "0.00", "60.00")
    assert (s["veg"]["items"], s["non_veg"]["items"], s["uncosted_lines"]) == (1, 2, 1)  # Lassi has no recipe
    trend = client.get(f"{API}/analytics/trend", params=span, headers=admin).json()
    assert [(p["period"], p["orders"], p["revenue"]) for p in trend] == [(today, 1, "620.00")]
    items = {i["name"]: i for i in client.get(f"{API}/analytics/items", params=span, headers=admin).json()}
    assert (items["Chicken Momo"]["quantity"], items["Chicken Momo"]["gross_profit"]) == (2, "284.00")  # 500 - 216
    assert items["Lassi"]["quantity"] == 1 and items["Lassi"]["uncosted_lines"] == 1

    # 10. One evening is far too little to learn from: every model says so instead of inventing results.
    for model in ("basket", "sales-forecast", "ingredient-forecast", "segmentation"):
        run = client.post(f"{API}/ml/{model}/train", headers=admin).json()
        assert run["status"] == "insufficient_data" and run["notes"], model
    assert client.get(f"{API}/ml/basket", headers=admin).json()["rules"] == []
    kinds = {r["model_type"] for r in client.get(f"{API}/ml/runs", headers=admin).json()}
    assert kinds == {"basket", "sales_forecast", "ingredient_forecast", "segmentation"}
    ledger_matches_cache(db)
