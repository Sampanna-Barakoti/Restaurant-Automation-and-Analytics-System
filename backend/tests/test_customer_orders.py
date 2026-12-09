import pytest
from sqlalchemy import select

from app.modules.orders.models import Order, OrderStatus, OrderStatusHistory
from app.modules.orders.service import transition
from app.modules.tables.models import RestaurantTable
from app.modules.users.models import RoleName
from tests.conftest import bearer

API = "/api/v1"


@pytest.fixture
def setup(client, db, make_user, login):
    admin_h = bearer(login(make_user("admin")))
    cat = client.post(f"{API}/menu/categories", json={"name": "Mains"}, headers=admin_h).json()

    def dish(name, price, **extra):
        body = {"category_id": cat["id"], "name": name, "price": price, "is_vegetarian": True, **extra}
        return client.post(f"{API}/menu/items", json=body, headers=admin_h).json()

    momo, dal, lassi = dish("Momo", "250.00"), dish("Dal Bhat", "300.00"), dish("Lassi", "150.50", is_available=False)
    tables = []
    for n in (1, 2):
        client.post(f"{API}/tables", json={"number": n}, headers=admin_h)
        token = db.scalars(select(RestaurantTable.qr_token).where(RestaurantTable.number == n)).one()
        visit = client.post(f"{API}/public/tables/{token}/session").json()
        tables.append({"Authorization": f"Bearer {visit['access_token']}"})
    return {"admin_h": admin_h, "momo": momo, "dal": dal, "lassi": lassi, "t1": tables[0], "t2": tables[1]}


def place(client, h, lines, note=None):
    return client.post(f"{API}/customer/orders", json={"items": lines, "special_instructions": note}, headers=h)


def test_place_order_uses_server_prices_and_starts_pending(client, db, setup):
    r = place(client, setup["t1"], [
        {"menu_item_id": setup["momo"]["id"], "quantity": 2, "special_instructions": "extra spicy", "unit_price": "1"},
        {"menu_item_id": setup["dal"]["id"], "quantity": 1},
    ], note="  no onions  ")
    assert r.status_code == 201, r.text
    o = r.json()
    assert o["status"] == "pending" and o["source"] == "customer" and o["table_number"] == 1
    assert o["subtotal"] == "800.00"  # 2 x 250 + 300; the client-sent price was ignored
    assert o["special_instructions"] == "no onions"
    assert o["items"][0]["special_instructions"] == "extra spicy" and o["items"][0]["line_total"] == "500.00"
    hist = db.scalars(select(OrderStatusHistory).where(OrderStatusHistory.order_id == o["id"])).all()
    assert [(h.from_status, h.to_status) for h in hist] == [(None, OrderStatus.PENDING)]


def test_price_snapshot_survives_menu_price_change(client, setup):
    o = place(client, setup["t1"], [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]).json()
    client.patch(f"{API}/menu/items/{setup['momo']['id']}", json={"price": "999.00"}, headers=setup["admin_h"])
    again = client.get(f"{API}/customer/orders", headers=setup["t1"]).json()
    assert [x["subtotal"] for x in again if x["id"] == o["id"]] == ["250.00"]


@pytest.mark.parametrize("case,code", [("sold_out", 409), ("duplicate", 400), ("inactive", 400), ("empty", 422), ("qty0", 422)])
def test_order_validation(client, setup, case, code):
    m = setup["momo"]["id"]
    lines = {
        "sold_out": [{"menu_item_id": setup["lassi"]["id"], "quantity": 1}],
        "duplicate": [{"menu_item_id": m, "quantity": 1}, {"menu_item_id": m, "quantity": 2}],
        "inactive": [{"menu_item_id": 999999, "quantity": 1}],
        "empty": [],
        "qty0": [{"menu_item_id": m, "quantity": 0}],
    }[case]
    r = place(client, setup["t1"], lines)
    assert r.status_code == code
    if case == "sold_out":
        assert "Lassi" in r.json()["detail"]


def test_customer_sees_only_own_visit(client, setup):
    mine = place(client, setup["t1"], [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]).json()
    place(client, setup["t2"], [{"menu_item_id": setup["dal"]["id"], "quantity": 1}])
    assert [o["id"] for o in client.get(f"{API}/customer/orders", headers=setup["t1"]).json()] == [mine["id"]]
    # Table 2 cannot cancel table 1's order.
    assert client.post(f"{API}/customer/orders/{mine['id']}/cancel", headers=setup["t2"]).status_code == 404


def test_staff_and_anonymous_cannot_use_customer_endpoints(client, setup):
    assert client.get(f"{API}/customer/orders").status_code == 401
    assert client.get(f"{API}/customer/orders", headers=setup["admin_h"]).status_code == 401


def test_cancel_only_while_pending(client, db, setup):
    o = place(client, setup["t1"], [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]).json()
    r = client.post(f"{API}/customer/orders/{o['id']}/cancel", headers=setup["t1"])
    assert r.status_code == 200 and r.json()["status"] == "cancelled"
    assert r.json()["status_reason"] == "Cancelled by customer"

    o2 = place(client, setup["t1"], [{"menu_item_id": setup["dal"]["id"], "quantity": 1}]).json()
    order = db.get(Order, o2["id"])
    transition(db, order, OrderStatus.ACCEPTED, role=RoleName.WAITER, actor_id=None)
    db.commit()
    assert client.post(f"{API}/customer/orders/{o2['id']}/cancel", headers=setup["t1"]).status_code == 409


def test_pending_order_limit(client, setup):
    line = [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]
    for _ in range(3):
        assert place(client, setup["t1"], line).status_code == 201
    assert place(client, setup["t1"], line).status_code == 429
    assert place(client, setup["t2"], line).status_code == 201  # limit is per visit


def test_closed_visit_cannot_order(client, db, setup, make_user, login):
    waiter_h = bearer(login(make_user("waiter")))
    table = db.scalars(select(RestaurantTable).where(RestaurantTable.number == 2)).one()
    client.post(f"{API}/tables/{table.id}/sessions/close", headers=waiter_h)
    assert place(client, setup["t2"], [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]).status_code == 401


def test_customer_session_reports_table_number(client, setup):
    assert client.get(f"{API}/customer/session", headers=setup["t2"]).json()["table_number"] == 2


# --- state machine rules (shared with waiter/kitchen phases) ---------------------

@pytest.mark.parametrize("start,to,role,ok", [
    ("pending", "accepted", RoleName.WAITER, True),
    ("pending", "accepted", RoleName.KITCHEN, False),
    ("pending", "preparing", RoleName.KITCHEN, False),  # must be accepted first
    ("accepted", "preparing", RoleName.KITCHEN, True),
    ("accepted", "preparing", RoleName.WAITER, False),
    ("preparing", "cancelled", RoleName.WAITER, False),  # only admin after cooking starts
    ("preparing", "cancelled", RoleName.ADMIN, True),
    ("completed", "cancelled", RoleName.ADMIN, False),
    ("ready", "served", RoleName.KITCHEN, True),
])
def test_transition_rules(client, db, setup, start, to, role, ok):
    from fastapi import HTTPException
    o = place(client, setup["t1"], [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]).json()
    order = db.get(Order, o["id"])
    order.status = OrderStatus(start)
    if ok:
        transition(db, order, OrderStatus(to), role=role, actor_id=None)
        assert order.status == OrderStatus(to)
    else:
        with pytest.raises(HTTPException):
            transition(db, order, OrderStatus(to), role=role, actor_id=None)
