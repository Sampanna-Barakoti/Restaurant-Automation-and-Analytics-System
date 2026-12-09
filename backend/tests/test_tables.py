import pytest
from sqlalchemy import select

from app.modules.orders.models import Order, OrderSource, OrderStatus
from app.modules.tables.models import DiningSession, RestaurantTable
from tests.conftest import bearer

API = "/api/v1"


@pytest.fixture
def admin_h(make_user, login):
    return bearer(login(make_user("admin")))


@pytest.fixture
def waiter_h(make_user, login):
    return bearer(login(make_user("waiter")))


def _create(client, h, number=1, **extra):
    r = client.post(f"{API}/tables", json={"number": number, **extra}, headers=h)
    assert r.status_code == 201, r.text
    return r.json()


def _token(db, table_id):
    return db.get(RestaurantTable, table_id).qr_token


# --- admin management -----------------------------------------------------------------

def test_admin_creates_table_with_qr_url(client, admin_h):
    t = _create(client, admin_h, number=5, capacity=6)
    assert t["status"] == "available" and t["capacity"] == 6
    assert t["qr_url"].startswith("http") and "/#/t/" in t["qr_url"]
    assert client.post(f"{API}/tables", json={"number": 5}, headers=admin_h).status_code == 409


@pytest.mark.parametrize("role,expected", [("waiter", 403), ("kitchen", 403)])
def test_only_admin_creates_tables(client, make_user, login, role, expected):
    h = bearer(login(make_user(role)))
    assert client.post(f"{API}/tables", json={"number": 7}, headers=h).status_code == expected


def test_kitchen_cannot_list_tables(client, make_user, login):
    assert client.get(f"{API}/tables", headers=bearer(login(make_user("kitchen")))).status_code == 403


def test_assign_waiter_must_be_active_waiter(client, admin_h, make_user):
    t = _create(client, admin_h)
    waiter, cook = make_user("waiter"), make_user("kitchen")
    r = client.patch(f"{API}/tables/{t['id']}", json={"assigned_waiter_id": waiter.id}, headers=admin_h)
    assert r.status_code == 200 and r.json()["assigned_waiter_name"] == waiter.full_name
    r = client.patch(f"{API}/tables/{t['id']}", json={"assigned_waiter_id": cook.id}, headers=admin_h)
    assert r.status_code == 400
    r = client.patch(f"{API}/tables/{t['id']}", json={"assigned_waiter_id": None}, headers=admin_h)
    assert r.status_code == 200 and r.json()["assigned_waiter_id"] is None


def test_regenerate_qr_invalidates_old_code(client, db, admin_h):
    t = _create(client, admin_h)
    old = _token(db, t["id"])
    r = client.post(f"{API}/tables/{t['id']}/regenerate-qr", headers=admin_h)
    assert r.status_code == 200 and r.json()["qr_url"] != t["qr_url"]
    assert client.post(f"{API}/public/tables/{old}/session").status_code == 404
    assert client.post(f"{API}/public/tables/{_token(db, t['id'])}/session").status_code == 200


# --- customer QR sessions ---------------------------------------------------------------

def test_scan_opens_one_shared_visit_and_occupies_table(client, db, admin_h):
    t = _create(client, admin_h, number=3)
    token = _token(db, t["id"])
    first = client.post(f"{API}/public/tables/{token}/session").json()
    second = client.post(f"{API}/public/tables/{token}/session").json()
    assert first["session_id"] == second["session_id"]
    assert first["table_number"] == 3
    listed = {x["id"]: x for x in client.get(f"{API}/tables", headers=admin_h).json()}
    assert listed[t["id"]]["status"] == "occupied"
    assert listed[t["id"]]["open_session_id"] == first["session_id"]


def test_customer_token_is_scoped_to_its_visit(client, db, admin_h, waiter_h):
    t = _create(client, admin_h)
    cust = client.post(f"{API}/public/tables/{_token(db, t['id'])}/session").json()
    ch = {"Authorization": f"Bearer {cust['access_token']}"}
    assert client.get(f"{API}/customer/session", headers=ch).json()["id"] == cust["session_id"]
    # A customer token is not a staff token.
    assert client.get(f"{API}/tables", headers=ch).status_code == 401
    assert client.get(f"{API}/auth/me", headers=ch).status_code == 401
    # And a staff token is not a customer token.
    assert client.get(f"{API}/customer/session", headers=waiter_h).status_code == 401
    # Once the visit closes, the customer token stops working.
    assert client.post(f"{API}/tables/{t['id']}/sessions/close", headers=waiter_h).status_code == 200
    assert client.get(f"{API}/customer/session", headers=ch).status_code == 401


def test_unknown_or_out_of_service_table_cannot_start_visit(client, db, admin_h, waiter_h):
    assert client.post(f"{API}/public/tables/not-a-real-token/session").status_code == 404
    t = _create(client, admin_h)
    client.patch(f"{API}/tables/{t['id']}/status", json={"status": "out_of_service"}, headers=waiter_h)
    assert client.post(f"{API}/public/tables/{_token(db, t['id'])}/session").status_code == 409


# --- waiter operations ------------------------------------------------------------------

def test_status_rules(client, admin_h, waiter_h):
    t = _create(client, admin_h)
    url = f"{API}/tables/{t['id']}/status"
    assert client.patch(url, json={"status": "cleaning"}, headers=waiter_h).json()["status"] == "cleaning"
    assert client.patch(url, json={"status": "occupied"}, headers=waiter_h).status_code == 422
    client.post(f"{API}/tables/{t['id']}/sessions", headers=waiter_h)
    assert client.patch(url, json={"status": "available"}, headers=waiter_h).status_code == 409


def test_waiter_opens_visit_idempotently(client, admin_h, waiter_h):
    t = _create(client, admin_h)
    a = client.post(f"{API}/tables/{t['id']}/sessions", headers=waiter_h).json()
    b = client.post(f"{API}/tables/{t['id']}/sessions", headers=waiter_h).json()
    assert a["id"] == b["id"] and a["status"] == "open"


def test_visit_with_orders_cannot_be_closed_here(client, db, admin_h, waiter_h):
    t = _create(client, admin_h)
    s = client.post(f"{API}/tables/{t['id']}/sessions", headers=waiter_h).json()
    db.add(Order(session_id=s["id"], source=OrderSource.WAITER, status=OrderStatus.ACCEPTED))
    db.commit()
    assert client.post(f"{API}/tables/{t['id']}/sessions/close", headers=waiter_h).status_code == 409


def test_cannot_deactivate_table_with_open_visit(client, admin_h, waiter_h):
    t = _create(client, admin_h)
    client.post(f"{API}/tables/{t['id']}/sessions", headers=waiter_h)
    r = client.patch(f"{API}/tables/{t['id']}", json={"is_active": False}, headers=admin_h)
    assert r.status_code == 409


def test_inactive_tables_hidden_by_default(client, admin_h):
    t = _create(client, admin_h)
    client.patch(f"{API}/tables/{t['id']}", json={"is_active": False}, headers=admin_h)
    assert t["id"] not in [x["id"] for x in client.get(f"{API}/tables", headers=admin_h).json()]
    all_ = client.get(f"{API}/tables?include_inactive=true", headers=admin_h).json()
    assert t["id"] in [x["id"] for x in all_]
