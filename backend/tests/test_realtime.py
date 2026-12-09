import pytest
from starlette.websockets import WebSocketDisconnect

from tests.conftest import bearer
from tests.test_customer_orders import place, setup  # noqa: F401  (fixture)

API = "/api/v1"


def token_of(headers):
    return headers["Authorization"].removeprefix("Bearer ")


def test_staff_and_customers_get_the_right_events(client, setup, make_user, login):  # noqa: F811
    waiter = bearer(login(make_user("waiter")))
    kitchen = bearer(login(make_user("kitchen")))
    momo = setup["momo"]["id"]
    with (
        client.websocket_connect(f"{API}/ws?token={token_of(waiter)}") as staff_ws,
        client.websocket_connect(f"{API}/ws?token={token_of(setup['t1'])}") as t1_ws,
        client.websocket_connect(f"{API}/ws?token={token_of(setup['t2'])}") as t2_ws,
    ):
        o = place(client, setup["t1"], [{"menu_item_id": momo, "quantity": 1}]).json()
        ev = staff_ws.receive_json()
        assert ev["type"] == "order.created" and ev["order"]["id"] == o["id"]
        assert t1_ws.receive_json()["order"]["status"] == "pending"

        client.post(f"{API}/orders/{o['id']}/accept", headers=waiter)
        client.post(f"{API}/orders/{o['id']}/start", headers=kitchen)
        client.post(f"{API}/orders/{o['id']}/ready", headers=kitchen)
        assert [t1_ws.receive_json()["order"]["status"] for _ in range(3)] == ["accepted", "preparing", "ready"]
        assert [staff_ws.receive_json()["order"]["status"] for _ in range(3)] == ["accepted", "preparing", "ready"]

        # Table 2's phone never saw table 1's order: its first event is its own.
        o2 = place(client, setup["t2"], [{"menu_item_id": momo, "quantity": 1}]).json()
        assert t2_ws.receive_json()["order"]["id"] == o2["id"]


@pytest.mark.parametrize("token", ["garbage", ""])
def test_bad_token_is_refused(client, token):
    with pytest.raises(WebSocketDisconnect) as e:
        with client.websocket_connect(f"{API}/ws?token={token}") as ws:
            ws.receive_json()
    assert e.value.code == 1008


def test_deactivated_staff_cannot_connect(client, make_user, login, db):
    user = make_user("waiter")
    h = bearer(login(user))
    user.is_active = False
    db.flush()
    with pytest.raises(WebSocketDisconnect):
        with client.websocket_connect(f"{API}/ws?token={token_of(h)}") as ws:
            ws.receive_json()


def test_kitchen_actions_and_roles(client, setup, make_user, login):  # noqa: F811
    waiter = bearer(login(make_user("waiter")))
    kitchen = bearer(login(make_user("kitchen")))
    o = place(client, setup["t1"], [{"menu_item_id": setup["momo"]["id"], "quantity": 1}]).json()
    url = f"{API}/orders/{o['id']}"
    assert client.post(f"{url}/start", headers=kitchen).status_code == 409  # not accepted yet
    client.post(f"{url}/accept", headers=waiter)
    assert client.post(f"{url}/start", headers=waiter).status_code == 403  # only kitchen/admin cook
    assert client.post(f"{url}/start", headers=kitchen).json()["status"] == "preparing"
    # Cooking started: the waiter can no longer edit or cancel.
    assert client.put(f"{url}/items", json={"items": [{"menu_item_id": setup["momo"]["id"], "quantity": 2}]},
                      headers=waiter).status_code == 409
    assert client.post(f"{url}/cancel", json={"reason": "x"}, headers=waiter).status_code == 403
    assert client.post(f"{url}/ready", headers=kitchen).json()["status"] == "ready"
    assert client.post(f"{url}/served", headers=kitchen).json()["status"] == "served"
