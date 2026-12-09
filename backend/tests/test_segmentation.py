"""Visit segmentation on three well-separated groups of 30 paid visits each (seeded jitter):
  A  lunch,     ~Rs 250,  1 portion (all veg),      ~30 min
  B  dinner,    ~Rs 2000, 6 portions (none veg),    ~90 min
  C  afternoon, ~Rs 500,  4 portions (half veg),    ~45 min
KMeans must find exactly these, and the silhouette verdict must say the structure is clear."""

from datetime import datetime, time, timedelta
from decimal import Decimal as D
from pathlib import Path

import numpy as np
import pytest

from app.core import clock
from app.core.config import settings
from app.modules.billing.models import Bill, BillStatus
from app.modules.menu.models import MenuCategory, MenuItem
from app.modules.ml import segmentation
from app.modules.ml.models import MLModelRun
from app.modules.orders.models import Order, OrderItem, OrderSource, OrderStatus
from app.modules.tables.models import DiningSession, RestaurantTable, SessionStatus
from tests.conftest import bearer

API = "/api/v1"
GROUPS = {"A": (12.0, 250, 1, 0, 30), "B": (19.5, 2000, 6, 6, 90), "C": (16.0, 500, 4, 2, 45)}
# name: (hour, spend, portions, non-veg portions, minutes)


@pytest.fixture(autouse=True)
def artifacts(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "ml_dir", str(tmp_path))
    return tmp_path


@pytest.fixture
def visits(db):
    cat = MenuCategory(name="Seg")
    db.add(cat)
    db.flush()
    veg = MenuItem(category_id=cat.id, name="Veg S", price=D(1), is_vegetarian=True)
    meat = MenuItem(category_id=cat.id, name="Meat S", price=D(1), is_vegetarian=False)
    table = RestaurantTable(number=97, qr_token="seg-test-token")
    db.add_all([veg, meat, table])
    db.flush()
    rng = np.random.RandomState(7)
    n = 0

    def visit(hour, spend, portions, meat_portions, minutes, paid=True, closed=True):
        nonlocal n
        n += 1
        opened = datetime.combine(clock.today() - timedelta(days=1 + n % 20), time(), clock.TZ) + timedelta(hours=hour)
        seat = table
        if not closed:  # one open visit per table
            seat = RestaurantTable(number=1000 + n, qr_token=f"seg-open-{n}")
            db.add(seat)
            db.flush()
        s = DiningSession(table_id=seat.id, opened_at=opened,
                          closed_at=opened + timedelta(minutes=minutes) if closed else None,
                          status=SessionStatus.CLOSED if closed else SessionStatus.OPEN)
        db.add(s)
        db.flush()
        lines = [OrderItem(menu_item_id=veg.id, quantity=portions - meat_portions, unit_price=D(1))] if portions > meat_portions else []
        if meat_portions:
            lines.append(OrderItem(menu_item_id=meat.id, quantity=meat_portions, unit_price=D(1)))
        db.add(Order(session_id=s.id, source=OrderSource.WAITER, status=OrderStatus.COMPLETED, items=lines))
        db.add(Bill(session_id=s.id, subtotal=D(round(spend, 2)), service_charge_rate=D(10), service_charge=D(0),
                    vat_rate=D(13), tax_amount=D(0), total=D(round(spend, 2)),
                    status=BillStatus.PAID if paid else BillStatus.UNPAID))

    def make(groups=GROUPS, each=30):
        for hour, spend, portions, meat_portions, minutes in groups.values():
            for _ in range(each):
                visit(hour + rng.uniform(-0.3, 0.3), spend + rng.uniform(-1, 1) * spend * 0.08, portions,
                      meat_portions, minutes + rng.uniform(-3, 3))
        db.flush()

    make.visit = visit
    return make


@pytest.fixture
def admin(client, make_user, login):
    return bearer(login(make_user("admin")))


def train(client, admin):
    r = client.post(f"{API}/ml/segmentation/train", headers=admin)
    assert r.status_code == 200, r.text
    return r.json()


def test_three_known_groups_are_recovered(client, db, visits, admin, artifacts):
    visits()
    run = train(client, admin)
    assert run["status"] == "success" and run["is_active"] and run["n_samples"] == 90
    m = run["metrics"]
    assert m["k"] == 3 and m["silhouette"] > 0.8 and m["structure"] == "clear"
    assert set(m["silhouette_by_k"]) == {"2", "3", "4", "5", "6"} and "anonymous" in m["note"]
    assert Path(db.get(MLModelRun, run["id"]).artifact_path).parent == artifacts

    out = client.get(f"{API}/ml/segmentation", headers=admin).json()
    assert out["structure"] == "clear" and out["run"]["id"] == run["id"]
    # Equal sizes, so ordered by time of day: A, C, B.
    a, c, b = out["segments"]
    assert [s["id"] for s in out["segments"]] == [1, 2, 3]
    assert [s["visits"] for s in out["segments"]] == [30, 30, 30] and a["share_pct"] == pytest.approx(33.3)
    assert (a["main_slot"], c["main_slot"], b["main_slot"]) == ("Lunch", "Afternoon", "Dinner")
    assert all(s["main_slot_pct"] == 100 for s in out["segments"])
    for seg, (hour, spend, portions, meat, minutes) in ((a, GROUPS["A"]), (c, GROUPS["C"]), (b, GROUPS["B"])):
        assert float(seg["avg_spend"]) == pytest.approx(spend, rel=0.08)
        assert seg["avg_portions"] == portions
        assert seg["avg_hour"] == pytest.approx(hour, abs=0.3)
        assert seg["avg_minutes"] == pytest.approx(minutes, abs=3)
        assert seg["veg_share_pct"] == pytest.approx(100 * (portions - meat) / portions)
    assert a["label"] == "Lunch, small orders, low spend, mostly vegetarian"
    assert c["label"] == "Afternoon, average-sized orders, low spend"
    assert b["label"] == "Dinner, large orders, high spend, hardly any vegetarian"


def test_only_paid_closed_visits_count(client, db, visits, admin):
    visits()
    for _ in range(25):
        visits.visit(12, 300, 2, 0, 30, paid=False)  # bill never paid
        visits.visit(12, 300, 2, 0, 30, closed=False)  # still at the table
    db.flush()
    assert train(client, admin)["metrics"]["visits"] == 90


def test_too_few_visits(client, db, visits, admin):
    visits(each=16)  # 48 visits
    run = train(client, admin)
    assert run["status"] == "insufficient_data" and not run["is_active"] and "found 48" in run["notes"]
    out = client.get(f"{API}/ml/segmentation", headers=admin).json()
    assert out["run"] is None and out["segments"] == [] and out["structure"] is None


def test_silhouette_verdicts():
    assert segmentation.structure(0.71) == "clear"
    assert segmentation.structure(0.38) == "moderate"
    assert segmentation.structure(0.25) == "moderate"
    assert segmentation.structure(0.12).startswith("weak")


def test_segmentation_access(client, make_user, login):
    waiter = bearer(login(make_user("waiter")))
    assert client.get(f"{API}/ml/segmentation", headers=waiter).status_code == 403
    assert client.post(f"{API}/ml/segmentation/train", headers=waiter).status_code == 403
    assert client.get(f"{API}/ml/segmentation").status_code == 401
