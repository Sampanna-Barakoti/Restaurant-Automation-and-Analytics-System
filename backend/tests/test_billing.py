from decimal import Decimal

import pytest
from sqlalchemy import select

from app.modules.billing.service import compute
from app.modules.orders.models import Order, OrderStatus
from app.modules.tables.models import DiningSession, RestaurantTable
from tests.conftest import bearer
from tests.test_customer_orders import place, setup  # noqa: F401  (fixture)

API = "/api/v1"
D = Decimal


@pytest.mark.parametrize("subtotal,discount,sc,vat,expected", [
    # base 1000 -> service 100 -> VAT 13% of 1100 = 143 -> 1243
    ("1000.00", "0", "10", "13", ("100.00", "143.00", "1243.00")),
    # base 899.50 -> service 89.95 -> VAT of 989.45 = 128.6285 -> 128.63 -> 1118.08
    ("999.50", "100.00", "10", "13", ("89.95", "128.63", "1118.08")),
    # half-up rounding: 0.05 x 10% = 0.005 -> 0.01
    ("0.05", "0", "10", "0", ("0.01", "0.00", "0.06")),
    ("500.00", "500.00", "10", "13", ("0.00", "0.00", "0.00")),  # fully discounted
    ("250.00", "0", "0", "0", ("0.00", "0.00", "250.00")),
])
def test_bill_maths(subtotal, discount, sc, vat, expected):
    t = compute(D(subtotal), D(discount), D(sc), D(vat))
    assert (t.service_charge, t.tax, t.total) == tuple(D(x) for x in expected)


@pytest.fixture
def served(client, db, setup, make_user, login):  # noqa: F811
    """Table 1 with one served order: 2 x Momo (250) + 1 x Dal (300) = 800."""
    w = bearer(login(make_user("waiter")))
    k = bearer(login(make_user("kitchen")))
    o = place(client, setup["t1"], [
        {"menu_item_id": setup["momo"]["id"], "quantity": 2},
        {"menu_item_id": setup["dal"]["id"], "quantity": 1},
    ]).json()
    for step, h in (("accept", w), ("start", k), ("ready", k), ("served", w)):
        assert client.post(f"{API}/orders/{o['id']}/{step}", headers=h).status_code == 200
    return {**setup, "w": w, "k": k, "order": o, "session_id": o["session_id"]}


def bill_for(client, s):
    return client.post(f"{API}/sessions/{s['session_id']}/bill", headers=s["w"])


def test_full_flow_closes_visit_and_completes_orders(client, db, served):
    s = served
    r = bill_for(client, s)
    assert r.status_code == 200, r.text
    b = r.json()
    assert [(line["name"], line["quantity"], line["line_total"]) for line in b["lines"]] == [
        ("Dal Bhat", 1, "300.00"), ("Momo", 2, "500.00")]
    assert (b["subtotal"], b["service_charge"], b["tax_amount"], b["total"]) == ("800.00", "80.00", "114.40", "994.40")
    assert b["status"] == "unpaid" and b["due"] == "994.40"
    # The customer can see it.
    assert client.get(f"{API}/customer/bill", headers=s["t1"]).json()["total"] == "994.40"

    r = client.post(f"{API}/bills/{b['id']}/payments", json={"method": "card", "amount": "400.00"}, headers=s["w"])
    assert r.json()["status"] == "partially_paid" and r.json()["due"] == "594.40"
    # No overpaying.
    assert client.post(f"{API}/bills/{b['id']}/payments", json={"method": "cash", "amount": "600.00"},
                       headers=s["w"]).status_code == 400
    # New orders are blocked while the bill is being paid.
    assert place(client, s["t1"], [{"menu_item_id": s["momo"]["id"], "quantity": 1}]).status_code == 409

    r = client.post(f"{API}/bills/{b['id']}/payments", json={"method": "cash", "amount": "594.40"}, headers=s["w"])
    out = r.json()
    assert out["status"] == "paid" and out["due"] == "0.00" and out["paid"] == "994.40"
    assert [p["method"] for p in out["payments"]] == ["card", "cash"]

    db.expire_all()
    assert db.get(Order, s["order"]["id"]).status == OrderStatus.COMPLETED
    session = db.get(DiningSession, s["session_id"])
    assert session.status.value == "closed"
    assert db.get(RestaurantTable, session.table_id).status.value == "cleaning"
    # The phone's visit token no longer works.
    assert client.get(f"{API}/customer/orders", headers=s["t1"]).status_code == 401
    # Paying again is refused.
    assert client.post(f"{API}/bills/{b['id']}/payments", json={"method": "cash", "amount": "1.00"},
                       headers=s["w"]).status_code == 409


def test_bill_needs_everything_served(client, served):
    s = served
    other = place(client, s["t1"], [{"menu_item_id": s["dal"]["id"], "quantity": 1}]).json()
    r = bill_for(client, s)
    assert r.status_code == 409 and f"#{other['id']} is pending" in r.json()["detail"]
    client.post(f"{API}/orders/{other['id']}/reject", json={"reason": "dup"}, headers=s["w"])
    assert bill_for(client, s).json()["subtotal"] == "800.00"  # rejected orders aren't billed


def test_stale_bill_must_be_refreshed(client, served):
    s = served
    b = bill_for(client, s).json()
    extra = place(client, s["t1"], [{"menu_item_id": s["dal"]["id"], "quantity": 1}]).json()
    for step, h in (("accept", s["w"]), ("start", s["k"]), ("ready", s["k"]), ("served", s["w"])):
        client.post(f"{API}/orders/{extra['id']}/{step}", headers=h)
    r = client.post(f"{API}/bills/{b['id']}/payments", json={"method": "cash", "amount": "1.00"}, headers=s["w"])
    assert r.status_code == 409 and "Refresh" in r.json()["detail"]
    b2 = bill_for(client, s).json()
    assert b2["id"] == b["id"] and b2["subtotal"] == "1100.00"


def test_discount_admin_only_and_before_payment(client, served):
    s = served
    b = bill_for(client, s).json()
    url = f"{API}/bills/{b['id']}/discount"
    assert client.post(url, json={"percent": "10", "reason": "Regular"}, headers=s["w"]).status_code == 403
    assert client.post(url, json={"percent": "10", "amount": "5", "reason": "x"}, headers=s["admin_h"]).status_code == 422
    assert client.post(url, json={"amount": "900", "reason": "x"}, headers=s["admin_h"]).status_code == 400
    r = client.post(url, json={"percent": "10", "reason": "Regular guest"}, headers=s["admin_h"]).json()
    # base 720 -> service 72 -> VAT 13% of 792 = 102.96 -> 894.96
    assert (r["discount_amount"], r["service_charge"], r["tax_amount"], r["total"]) == (
        "80.00", "72.00", "102.96", "894.96")
    assert r["discount_reason"] == "Regular guest"
    client.post(f"{API}/bills/{b['id']}/payments", json={"method": "cash", "amount": "10.00"}, headers=s["w"])
    assert client.post(url, json={"amount": "0", "reason": "undo"}, headers=s["admin_h"]).status_code == 409


def test_refund_admin_only_money_only(client, served):
    s = served
    b = bill_for(client, s).json()
    client.post(f"{API}/bills/{b['id']}/payments", json={"method": "cash", "amount": b["total"]}, headers=s["w"])
    url = f"{API}/bills/{b['id']}/refund"
    assert client.post(url, json={"method": "cash", "amount": "10", "reason": "x"}, headers=s["w"]).status_code == 403
    assert client.post(url, json={"method": "cash", "amount": "5000", "reason": "x"},
                       headers=s["admin_h"]).status_code == 400
    r = client.post(url, json={"method": "cash", "amount": "100.00", "reason": "Cold food"}, headers=s["admin_h"]).json()
    assert r["status"] == "paid" and r["paid"] == "894.40" and r["due"] == "0.00"
    assert r["payments"][-1]["reference"] == "Refund: Cold food"
    r = client.post(url, json={"method": "cash", "amount": "894.40", "reason": "Complaint"}, headers=s["admin_h"]).json()
    assert r["status"] == "refunded"


def test_rates_are_frozen_on_the_bill_and_settings_admin_only(client, served):
    s = served
    assert client.get(f"{API}/settings", headers=s["w"]).json()["vat_rate"] == "13.00"
    assert client.patch(f"{API}/settings", json={"vat_rate": "15"}, headers=s["w"]).status_code == 403
    assert client.patch(f"{API}/settings", json={"vat_rate": "101"}, headers=s["admin_h"]).status_code == 422
    b = bill_for(client, s).json()
    client.post(f"{API}/bills/{b['id']}/payments", json={"method": "cash", "amount": "1.00"}, headers=s["w"])
    assert client.patch(f"{API}/settings", json={"vat_rate": "15"}, headers=s["admin_h"]).json()["vat_rate"] == "15.00"
    assert client.get(f"{API}/bills/{b['id']}", headers=s["w"]).json()["vat_rate"] == "13.00"
    listed = client.get(f"{API}/bills", headers=s["admin_h"]).json()
    assert [x["id"] for x in listed] == [b["id"]]


def test_nothing_served_and_closed_visit(client, db, setup, make_user, login):  # noqa: F811
    w = bearer(login(make_user("waiter")))
    sid = client.get(f"{API}/customer/session", headers=setup["t2"]).json()["id"]
    assert client.post(f"{API}/sessions/{sid}/bill", headers=w).status_code == 409
    assert client.post(f"{API}/sessions/999999/bill", headers=w).status_code == 404
