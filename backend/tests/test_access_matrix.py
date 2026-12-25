"""Who may call what: every route x every kind of caller, from a policy written here by hand.

The policy is the design (docs/PLAN.md), not a copy of the code's decorators. A route missing from it fails
the test, so a new endpoint cannot ship without someone deciding who may call it.

"Denied" means 401 or 403. "Allowed" means anything else: the calls use ids that do not exist and empty bodies,
so an allowed caller gets 404 or 422, which proves the guard let them through without changing any data.
Rules that depend on the order's current status (who may accept, cook, serve...) are in the second half."""

import pytest
from sqlalchemy import select

from app.modules.orders.models import Order, OrderStatus
from app.modules.orders.service import transition
from app.modules.tables.models import RestaurantTable
from app.modules.users.models import RoleName
from tests.conftest import bearer

API = "/api/v1"
ALL = {"anon", "customer", "waiter", "kitchen", "admin"}
STAFF = {"waiter", "kitchen", "admin"}
WAITER_ADMIN = {"waiter", "admin"}
KITCHEN_ADMIN = {"kitchen", "admin"}
ADMIN = {"admin"}
CUSTOMER = {"customer"}

# Paths are relative to /api/v1 except the two unversioned ones.
POLICY: dict[tuple[str, str], set[str]] = {
    # public
    ("GET", "/"): ALL, ("GET", "/health"): ALL, ("GET", "/meta"): ALL,
    ("POST", "/auth/login"): ALL, ("POST", "/auth/refresh"): ALL,
    ("POST", "/public/tables/{qr_token}/session"): ALL,
    ("GET", "/menu/categories"): ALL, ("GET", "/menu/items"): ALL,  # the customer menu
    ("GET", "/offers"): ALL,  # current offers; ?include_inactive is admin-only and checked in test_offers
    # any signed-in staff member
    ("GET", "/auth/me"): STAFF, ("GET", "/settings"): STAFF, ("GET", "/units"): STAFF,
    ("GET", "/orders"): STAFF, ("GET", "/orders/{order_id}"): STAFF,
    ("POST", "/orders/{order_id}/start"): STAFF, ("POST", "/orders/{order_id}/ready"): STAFF,
    ("POST", "/orders/{order_id}/served"): STAFF,  # which roles may make each move depends on the status: see below
    # the table's own phone
    ("GET", "/customer/session"): CUSTOMER, ("GET", "/customer/orders"): CUSTOMER,
    ("POST", "/customer/orders"): CUSTOMER, ("POST", "/customer/orders/{order_id}/cancel"): CUSTOMER,
    ("GET", "/customer/bill"): CUSTOMER, ("GET", "/customer/recommendations"): CUSTOMER,
    # waiter and admin: running the floor
    ("POST", "/orders"): WAITER_ADMIN, ("POST", "/orders/{order_id}/accept"): WAITER_ADMIN,
    ("POST", "/orders/{order_id}/reject"): WAITER_ADMIN, ("POST", "/orders/{order_id}/cancel"): WAITER_ADMIN,
    ("PUT", "/orders/{order_id}/items"): WAITER_ADMIN, ("GET", "/recommendations"): WAITER_ADMIN,
    ("GET", "/tables"): WAITER_ADMIN, ("PATCH", "/tables/{table_id}/status"): WAITER_ADMIN,
    ("POST", "/tables/{table_id}/sessions"): WAITER_ADMIN, ("POST", "/tables/{table_id}/sessions/close"): WAITER_ADMIN,
    ("POST", "/sessions/{session_id}/bill"): WAITER_ADMIN, ("GET", "/bills/{bill_id}"): WAITER_ADMIN,
    ("POST", "/bills/{bill_id}/payments"): WAITER_ADMIN,
    # kitchen and admin: stock on the shelf and what is sold out
    ("GET", "/inventory/ingredients"): KITCHEN_ADMIN, ("GET", "/inventory/batches"): KITCHEN_ADMIN,
    ("GET", "/inventory/alerts"): KITCHEN_ADMIN, ("GET", "/menu/items/{item_id}/recipe"): KITCHEN_ADMIN,
    ("PATCH", "/menu/items/{item_id}/availability"): KITCHEN_ADMIN, ("POST", "/waste"): KITCHEN_ADMIN,
    ("GET", "/waste"): KITCHEN_ADMIN, ("GET", "/waste/summary"): KITCHEN_ADMIN,
    # admin only: money, setup, people, analytics, ML
    **{(m, p): ADMIN for m, p in [
        ("GET", "/analytics/summary"), ("GET", "/analytics/trend"), ("GET", "/analytics/items"),
        ("GET", "/analytics/categories"), ("GET", "/analytics/ingredients"),
        ("GET", "/bills"), ("POST", "/bills/{bill_id}/discount"), ("POST", "/bills/{bill_id}/refund"),
        ("POST", "/inventory/adjustments"),         ("POST", "/inventory/ingredients"), ("PATCH", "/inventory/ingredients/{ingredient_id}"),
        ("GET", "/inventory/movements"),
        ("POST", "/menu/categories"), ("PATCH", "/menu/categories/{category_id}"), ("POST", "/menu/items"),
        ("PATCH", "/menu/items/{item_id}"), ("POST", "/menu/items/{item_id}/image"),
        ("PUT", "/menu/items/{item_id}/recipe"),
        ("POST", "/offers"), ("PATCH", "/offers/{offer_id}"), ("POST", "/offers/{offer_id}/image"),
        ("GET", "/ml/basket"), ("POST", "/ml/basket/train"), ("GET", "/ml/ingredient-forecast"),
        ("POST", "/ml/ingredient-forecast/train"), ("GET", "/ml/runs"), ("GET", "/ml/sales-forecast"),
        ("POST", "/ml/sales-forecast/train"), ("GET", "/ml/segmentation"), ("POST", "/ml/segmentation/train"),
        ("GET", "/purchase-orders"), ("POST", "/purchase-orders"), ("PATCH", "/purchase-orders/{po_id}"),
        ("POST", "/purchase-orders/{po_id}/receive"),
        ("PATCH", "/settings"),
        ("GET", "/suppliers"), ("POST", "/suppliers"), ("PATCH", "/suppliers/{supplier_id}"),
        ("POST", "/tables"), ("PATCH", "/tables/{table_id}"), ("POST", "/tables/{table_id}/regenerate-qr"),
        ("GET", "/users"), ("POST", "/users"), ("GET", "/users/{user_id}"), ("PATCH", "/users/{user_id}"),
    ]},
}

UNVERSIONED = {"/", "/health"}


def _routes() -> set[tuple[str, str]]:
    from app.main import app

    found = set()
    for path, methods in app.openapi()["paths"].items():
        for method in methods:
            found.add((method.upper(), path if path in UNVERSIONED else path.removeprefix(API)))
    return found


def test_every_route_has_a_declared_policy():
    routes = _routes()
    assert routes - POLICY.keys() == set(), "new routes need a line in POLICY"
    assert POLICY.keys() - routes == set(), "POLICY lists routes that no longer exist"


@pytest.fixture
def actors(client, db, make_user, login):
    """A header set for every kind of caller, including a real customer table session."""
    admin, waiter, kitchen = (bearer(login(make_user(r))) for r in ("admin", "waiter", "kitchen"))
    client.post(f"{API}/tables", json={"number": 1}, headers=admin)
    token = db.scalars(select(RestaurantTable.qr_token).where(RestaurantTable.number == 1)).one()
    customer = {"Authorization": f"Bearer {client.post(f'{API}/public/tables/{token}/session').json()['access_token']}"}
    return {"anon": {}, "customer": customer, "waiter": waiter, "kitchen": kitchen, "admin": admin}


def _call(client, method, path, headers):
    url = path if path in UNVERSIONED else API + path
    url = url.replace("{qr_token}", "no-such-token")
    for name in ("order_id", "table_id", "session_id", "bill_id", "item_id", "ingredient_id", "category_id",
                 "po_id", "supplier_id", "user_id"):
        url = url.replace("{" + name + "}", "999999")
    if path == "/auth/login":
        return client.post(url, data={}, headers=headers)
    return client.request(method, url, json={} if method in {"POST", "PUT", "PATCH"} else None, headers=headers)


@pytest.mark.parametrize("route", sorted(POLICY), ids=lambda r: f"{r[0]} {r[1]}")
def test_each_caller_gets_exactly_the_access_the_policy_gives_them(client, actors, route):
    allowed = POLICY[route]
    for actor in ALL:
        r = _call(client, *route, actors[actor])
        denied = r.status_code in (401, 403)
        assert denied == (actor not in allowed), f"{actor} -> {r.status_code} {r.text[:120]}"
        if actor == "anon" and denied:
            assert r.status_code == 401  # "who are you?", not "you may not"
        if denied and actor != "anon":
            assert r.status_code in (401, 403)


def test_a_staff_token_is_not_a_customer_and_the_other_way_round(client, actors):
    r = client.get(f"{API}/customer/orders", headers=actors["admin"])
    assert r.status_code == 401
    assert client.get(f"{API}/orders", headers=actors["customer"]).status_code == 401


# --- rules that depend on the order's status: who may make each move ---------------------

# docs/PLAN.md section 7: the waiter accepts and rejects, the kitchen cooks and marks ready, either serves; the admin may do all.
MOVES = [
    # (from status, endpoint, body, roles allowed)
    (OrderStatus.PENDING, "accept", None, WAITER_ADMIN),
    (OrderStatus.PENDING, "reject", {"reason": "sold out"}, WAITER_ADMIN),
    (OrderStatus.PENDING, "cancel", {"reason": "changed mind"}, WAITER_ADMIN),
    (OrderStatus.ACCEPTED, "start", None, KITCHEN_ADMIN),
    (OrderStatus.ACCEPTED, "cancel", {"reason": "changed mind"}, WAITER_ADMIN),
    (OrderStatus.PREPARING, "ready", None, KITCHEN_ADMIN),
    (OrderStatus.READY, "served", None, STAFF),  # waiter or kitchen
]
PATH_TO = {  # how to get an order into each starting status
    OrderStatus.PENDING: [],
    OrderStatus.ACCEPTED: [OrderStatus.ACCEPTED],
    OrderStatus.PREPARING: [OrderStatus.ACCEPTED, OrderStatus.PREPARING],
    OrderStatus.READY: [OrderStatus.ACCEPTED, OrderStatus.PREPARING, OrderStatus.READY],
}


@pytest.fixture
def new_order(client, db, actors):
    """Places a customer order (a stock-free dish) and walks it to a status through the real service."""
    admin = actors["admin"]
    cat = client.post(f"{API}/menu/categories", json={"name": "Mains"}, headers=admin).json()
    dish = client.post(f"{API}/menu/items", json={"category_id": cat["id"], "name": "Tea", "price": "50.00",
                                                  "is_vegetarian": True}, headers=admin).json()

    def make(status: OrderStatus) -> int:
        o = client.post(f"{API}/customer/orders", json={"items": [{"menu_item_id": dish["id"], "quantity": 1}]},
                        headers=actors["customer"]).json()
        order = db.get(Order, o["id"])
        for step in PATH_TO[status]:
            transition(db, order, step, role=RoleName.ADMIN, actor_id=None)
        db.commit()
        return o["id"]

    return make


@pytest.mark.parametrize("status,action,body,roles", MOVES, ids=lambda v: v if isinstance(v, str) else None)
def test_each_role_may_make_only_its_own_order_moves(client, actors, new_order, status, action, body, roles):
    for role in sorted(STAFF):
        order_id = new_order(status)  # fresh each time: a successful move changes the status
        r = client.post(f"{API}/orders/{order_id}/{action}", json=body, headers=actors[role])
        expected = 200 if role in roles else 403
        assert r.status_code == expected, f"{role} {action} on a {status.value} order -> {r.status_code} {r.text[:100]}"
    # The customer and anonymous callers never reach the state machine.
    order_id = new_order(status)
    for who in ("customer", "anon"):
        assert client.post(f"{API}/orders/{order_id}/{action}", json=body, headers=actors[who]).status_code == 401


def test_moves_out_of_order_are_refused_for_everyone(client, actors, new_order):
    order_id = new_order(OrderStatus.PENDING)
    for action in ("start", "ready", "served"):
        for role in ("admin", "kitchen", "waiter"):
            r = client.post(f"{API}/orders/{order_id}/{action}", headers=actors[role])
            assert r.status_code in (403, 409), f"{role} {action} on a pending order -> {r.status_code}"
    ready = new_order(OrderStatus.READY)
    assert client.post(f"{API}/orders/{ready}/accept", headers=actors["admin"]).status_code == 409


def test_customers_cannot_touch_another_tables_orders(client, db, actors, new_order):
    admin = actors["admin"]
    client.post(f"{API}/tables", json={"number": 2}, headers=admin)
    token = db.scalars(select(RestaurantTable.qr_token).where(RestaurantTable.number == 2)).one()
    other = {"Authorization": f"Bearer {client.post(f'{API}/public/tables/{token}/session').json()['access_token']}"}
    mine = new_order(OrderStatus.PENDING)
    assert client.get(f"{API}/customer/orders", headers=other).json() == []
    assert client.post(f"{API}/customer/orders/{mine}/cancel", json={"reason": "x"}, headers=other).status_code == 404
    assert db.get(Order, mine).status == OrderStatus.PENDING
