from sqlalchemy import select

from app.modules.orders.models import OrderStatus, OrderStatusHistory
from app.modules.tables.models import RestaurantTable
from tests.conftest import bearer
from tests.test_customer_orders import place, setup  # noqa: F401  (fixture)

API = "/api/v1"


def staff(make_user, login, role):
    return bearer(login(make_user(role)))


def test_waiter_sees_and_accepts_customer_order(client, db, setup, make_user, login):  # noqa: F811
    w = staff(make_user, login, "waiter")
    o = place(client, setup["t1"], [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]).json()

    listed = client.get(f"{API}/orders", headers=w).json()
    assert [x["id"] for x in listed] == [o["id"]]
    assert client.get(f"{API}/orders?status=accepted", headers=w).json() == []

    r = client.post(f"{API}/orders/{o['id']}/accept", headers=w)
    assert r.status_code == 200 and r.json()["status"] == "accepted"
    # Second waiter tapping a moment later gets a clear conflict, not a double accept.
    assert client.post(f"{API}/orders/{o['id']}/accept", headers=w).status_code == 409
    # The customer can no longer cancel it.
    assert client.post(f"{API}/customer/orders/{o['id']}/cancel", headers=setup["t1"]).status_code == 409
    hist = db.scalars(select(OrderStatusHistory.to_status).where(OrderStatusHistory.order_id == o["id"])).all()
    assert hist == [OrderStatus.PENDING, OrderStatus.ACCEPTED]


def test_reject_needs_reason_and_customer_sees_it(client, setup, make_user, login):  # noqa: F811
    w = staff(make_user, login, "waiter")
    o = place(client, setup["t1"], [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]).json()
    assert client.post(f"{API}/orders/{o['id']}/reject", json={"reason": ""}, headers=w).status_code == 422
    r = client.post(f"{API}/orders/{o['id']}/reject", json={"reason": "Kitchen closing"}, headers=w)
    assert r.json()["status"] == "rejected"
    mine = client.get(f"{API}/customer/orders", headers=setup["t1"]).json()
    assert mine[0]["status_reason"] == "Kitchen closing"


def test_role_rules(client, setup, make_user, login):  # noqa: F811
    k = staff(make_user, login, "kitchen")
    o = place(client, setup["t1"], [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]).json()
    assert client.get(f"{API}/orders", headers=k).status_code == 200  # kitchen may read
    assert client.post(f"{API}/orders/{o['id']}/accept", headers=k).status_code == 403
    assert client.post(f"{API}/orders", json={"table_id": 1, "items": []}, headers=k).status_code in (403, 422)
    # Customer tokens can't use staff endpoints.
    assert client.get(f"{API}/orders", headers=setup["t1"]).status_code == 401
    # Served only from READY.
    w = staff(make_user, login, "waiter")
    assert client.post(f"{API}/orders/{o['id']}/served", headers=w).status_code == 409


def test_waiter_orders_for_table_straight_to_kitchen(client, db, setup, make_user, login):  # noqa: F811
    w = staff(make_user, login, "waiter")
    client.post(f"{API}/tables", json={"number": 7}, headers=setup["admin_h"])
    t7 = db.scalars(select(RestaurantTable).where(RestaurantTable.number == 7)).one()
    r = client.post(f"{API}/orders", json={
        "table_id": t7.id, "items": [{"menu_item_id": setup["dal"]["id"], "quantity": 2}],
    }, headers=w)
    assert r.status_code == 201, r.text
    o = r.json()
    assert o["status"] == "accepted" and o["source"] == "waiter" and o["table_number"] == 7
    assert o["subtotal"] == "600.00"
    db.refresh(t7)
    assert t7.status.value == "occupied"  # the visit was opened
    # Sold-out dishes are refused for waiters too.
    r = client.post(f"{API}/orders", json={
        "table_id": t7.id, "items": [{"menu_item_id": setup["lassi"]["id"], "quantity": 1}],
    }, headers=w)
    assert r.status_code == 409
    assert client.post(f"{API}/orders", json={
        "table_id": 99999, "items": [{"menu_item_id": setup["dal"]["id"], "quantity": 1}],
    }, headers=w).status_code == 404


def test_edit_items_keeps_old_prices_and_logs(client, db, setup, make_user, login):  # noqa: F811
    w = staff(make_user, login, "waiter")
    momo, dal = setup["momo"]["id"], setup["dal"]["id"]
    o = place(client, setup["t1"], [{"menu_item_id": momo, "quantity": 1}]).json()
    client.patch(f"{API}/menu/items/{momo}", json={"price": "999.00"}, headers=setup["admin_h"])

    r = client.put(f"{API}/orders/{o['id']}/items", json={"items": [
        {"menu_item_id": momo, "quantity": 3, "special_instructions": "less oil"},
        {"menu_item_id": dal, "quantity": 1},
    ]}, headers=w)
    assert r.status_code == 200, r.text
    out = r.json()
    assert out["subtotal"] == "1050.00"  # 3 x 250 (old price kept) + 300
    assert out["items"][0]["special_instructions"] == "less oil"

    r = client.put(f"{API}/orders/{o['id']}/items", json={"items": [{"menu_item_id": dal, "quantity": 2}]}, headers=w)
    assert [(i["name"], i["quantity"]) for i in r.json()["items"]] == [("Dal Bhat", 2)]
    notes = db.scalars(select(OrderStatusHistory.note).where(OrderStatusHistory.order_id == o["id"])).all()
    assert any(n and "Items changed" in n for n in notes)


def test_edit_rules(client, db, setup, make_user, login):  # noqa: F811
    w = staff(make_user, login, "waiter")
    momo, lassi = setup["momo"]["id"], setup["lassi"]["id"]
    o = place(client, setup["t1"], [{"menu_item_id": momo, "quantity": 2}]).json()
    # A dish that sells out after ordering may stay, but can't be increased or added.
    client.patch(f"{API}/menu/items/{momo}/availability", json={"is_available": False}, headers=setup["admin_h"])
    url = f"{API}/orders/{o['id']}/items"
    assert client.put(url, json={"items": [{"menu_item_id": momo, "quantity": 1}]}, headers=w).status_code == 200
    assert client.put(url, json={"items": [{"menu_item_id": momo, "quantity": 3}]}, headers=w).status_code == 409
    assert client.put(url, json={"items": [{"menu_item_id": lassi, "quantity": 1}]}, headers=w).status_code == 409
    assert client.put(url, json={"items": []}, headers=w).status_code == 422
    # Not after cooking has started.
    client.post(f"{API}/orders/{o['id']}/cancel", json={"reason": "Changed mind"}, headers=w)
    assert client.put(url, json={"items": [{"menu_item_id": momo, "quantity": 1}]}, headers=w).status_code == 409
