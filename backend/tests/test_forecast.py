"""Forecasting on fixtures with known answers.

Perfectly periodic history (the same weekly pattern every week): "same weekday last week" is exact, so the
baseline must win and the forecast must be the pattern itself. Pattern + seeded noise: averaging by weekday
beats copying a noisy last week, so the model must win and the run must record both errors."""

from datetime import date, datetime, time, timedelta
from decimal import Decimal
from pathlib import Path

import numpy as np
import pytest
from sqlalchemy import select

from app.core import clock
from app.core.config import settings
from app.modules.inventory.models import Ingredient
from app.modules.menu.models import MenuCategory, MenuItem, RecipeIngredient
from app.modules.ml import forecast
from app.modules.ml.models import MLModelRun, SalesForecast
from app.modules.orders.models import Order, OrderItem, OrderSource, OrderStatus
from app.modules.tables.models import DiningSession, RestaurantTable, SessionStatus
from tests.conftest import bearer

API = "/api/v1"
D = Decimal
YESTERDAY = clock.today() - timedelta(days=1)
REVENUE = [1000, 1200, 1100, 1300, 2000, 2500, 1800]  # by weekday, Monday first
MOMO = [10, 12, 11, 13, 20, 25, 18]  # portions by weekday
SOUP = [5, 5, 5, 5, 8, 10, 8]


@pytest.fixture(autouse=True)
def artifacts(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "ml_dir", str(tmp_path))
    return tmp_path


@pytest.fixture
def shop(db):
    cat = MenuCategory(name="Forecast")
    db.add(cat)
    db.flush()
    table = RestaurantTable(number=98, qr_token="forecast-test-token")
    db.add(table)
    db.flush()
    session = DiningSession(table_id=table.id, status=SessionStatus.CLOSED)
    db.add(session)
    db.flush()

    def dish(name, price="1.00"):
        d = MenuItem(category_id=cat.id, name=name, price=D(price), is_vegetarian=False)
        db.add(d)
        db.flush()
        return d

    def sell(day: date, dish: MenuItem, qty: int, price="1.00", status=OrderStatus.COMPLETED):
        db.add(Order(session_id=session.id, source=OrderSource.WAITER, status=status,
                     created_at=datetime.combine(day, time(12), clock.TZ),
                     items=[OrderItem(menu_item_id=dish.id, quantity=qty, unit_price=D(price))]))

    return dish, sell


def days_back(n: int):
    return [YESTERDAY - timedelta(days=i) for i in range(n - 1, -1, -1)]


@pytest.fixture
def admin(client, make_user, login):
    return bearer(login(make_user("admin")))


def post(client, admin, path):
    r = client.post(f"{API}/ml/{path}/train", headers=admin)
    assert r.status_code == 200, r.text
    return r.json()


def test_error_measures():
    mae, rmse = forecast.mae_rmse([1, 2, 3], [2, 2, 5])
    assert mae == pytest.approx(1.0) and rmse == pytest.approx((5 / 3) ** 0.5)


def test_features_only_look_back_a_week_or_more():
    import pandas as pd
    y = pd.Series(range(100), index=pd.date_range("2026-01-01", periods=100), dtype=float)
    f = forecast.features(y)
    row = f.iloc[60]
    assert (row.lag7, row.lag14, row.lag21, row.lag28) == (53, 46, 39, 32)
    assert row.mean7 == pytest.approx(np.mean([53 - i for i in range(7)]))  # the week ending 7 days earlier
    assert row.dow == y.index[60].day_of_week


def test_periodic_history_baseline_wins_and_forecast_is_the_pattern(client, db, shop, admin):
    dish, sell = shop
    d = dish("Plain")
    for day in days_back(120):
        sell(day, d, REVENUE[day.weekday()])
    # None of these may count: unpaid orders, and today's unfinished day.
    sell(YESTERDAY, d, 99999, status=OrderStatus.CANCELLED)
    sell(clock.today(), d, 99999)
    db.flush()

    run = post(client, admin, "sales-forecast")
    assert run["status"] == "success" and run["is_active"] and run["data_source"] == "real"
    assert (run["train_from"], run["train_to"]) == (str(YESTERDAY - timedelta(days=119)), str(YESTERDAY))
    m = run["metrics"]
    assert m["baseline_mae"] == 0 and m["baseline_rmse"] == 0 and m["test_rows"] == 28
    assert m["method"] == "baseline" and m["beats_baseline"] is False and "artifact_path" not in run
    assert db.get(MLModelRun, run["id"]).artifact_path is None  # nothing fitted, nothing to save

    out = client.get(f"{API}/ml/sales-forecast", headers=admin).json()
    assert [f["day"] for f in out["forecast"]] == [str(clock.today() + timedelta(days=i)) for i in range(7)]
    for f in out["forecast"]:
        expected = f"{REVENUE[date.fromisoformat(f['day']).weekday()]}.00"
        assert (f["predicted"], f["lower"], f["upper"]) == (expected, expected, expected)  # no test error, no range
    assert len(out["history"]) == 28 and out["history"][-1]["day"] == str(YESTERDAY)
    assert out["history"][-1]["value"] == f"{REVENUE[YESTERDAY.weekday()]}.00"  # the cancelled order is not in it


def test_noisy_history_model_beats_baseline_and_is_saved(client, db, shop, admin, artifacts):
    dish, sell = shop
    d = dish("Noisy")
    noise = np.random.RandomState(1).normal(0, 150, 120).round()
    for i, day in enumerate(days_back(120)):
        sell(day, d, int(REVENUE[day.weekday()] + noise[i]))
    db.flush()

    run = post(client, admin, "sales-forecast")
    m = run["metrics"]
    assert run["status"] == "success"
    assert m["beats_baseline"] is True and m["method"] == "model" and m["model_mae"] < m["baseline_mae"]
    assert m["improvement_pct"] > 10
    path = Path(db.get(MLModelRun, run["id"]).artifact_path)
    assert path.exists() and path.parent == artifacts

    rows = list(db.scalars(select(SalesForecast).where(SalesForecast.model_run_id == run["id"])
                           .order_by(SalesForecast.period_start)))
    assert len(rows) == 7
    for r in rows:
        assert r.lower_bound <= r.predicted_revenue <= r.upper_bound
        assert abs(r.predicted_revenue - REVENUE[r.period_start.weekday()]) < 250  # near the weekday's true level


def test_too_little_history_gives_no_forecast(client, db, shop, admin):
    dish, sell = shop
    d = dish("Short")
    for day in days_back(60):
        sell(day, d, 1000)
    db.flush()
    for path in ("sales-forecast", "ingredient-forecast"):
        run = post(client, admin, path)
        assert run["status"] == "insufficient_data" and not run["is_active"] and "84 days" in run["notes"]
    assert db.scalars(select(SalesForecast)).first() is None
    out = client.get(f"{API}/ml/sales-forecast", headers=admin).json()
    assert out["run"] is None and out["forecast"] == [] and out["last_attempt"]["status"] == "insufficient_data"
    assert client.get(f"{API}/ml/ingredient-forecast", headers=admin).json()["items"] == []


def test_no_orders_at_all(client, admin):
    assert post(client, admin, "sales-forecast")["status"] == "insufficient_data"
    assert post(client, admin, "ingredient-forecast")["status"] == "insufficient_data"


def test_ingredient_demand_through_recipes_and_units(client, db, shop, admin):
    dish, sell = shop
    momo, soup, plain = dish("Momo F"), dish("Soup F"), dish("No recipe F")
    flour = Ingredient(name="Flour F", base_unit="g", current_stock=D("100000"))
    chicken = Ingredient(name="Chicken F", base_unit="g")
    db.add_all([flour, chicken])
    db.flush()
    db.add_all([
        RecipeIngredient(menu_item_id=momo.id, ingredient_id=flour.id, quantity=D("0.1"), unit_code="kg"),  # 100 g
        RecipeIngredient(menu_item_id=momo.id, ingredient_id=chicken.id, quantity=D("150"), unit_code="g"),
        RecipeIngredient(menu_item_id=soup.id, ingredient_id=chicken.id, quantity=D("50"), unit_code="g"),
    ])
    for day in days_back(120):
        sell(day, momo, MOMO[day.weekday()])
        sell(day, soup, SOUP[day.weekday()])
        sell(day, plain, 3)
    db.flush()

    run = post(client, admin, "ingredient-forecast")
    assert run["status"] == "success"
    assert run["metrics"]["baseline_mae"] == 0 and run["metrics"]["method"] == "baseline"
    assert (run["metrics"]["dishes"], run["metrics"]["dishes_without_recipe"]) == (3, 1)

    days = [clock.today() + timedelta(days=i) for i in range(7)]
    flour_need = [D(MOMO[d.weekday()] * 100) for d in days]
    chicken_need = [D(MOMO[d.weekday()] * 150 + SOUP[d.weekday()] * 50) for d in days]
    # Chicken stock covers exactly the first three days plus 1 g, so day four is the first short day.
    chicken.current_stock = sum(chicken_need[:3]) + 1
    db.flush()

    items = {i["name"]: i for i in client.get(f"{API}/ml/ingredient-forecast", headers=admin).json()["items"]}
    assert set(items) == {"Flour F", "Chicken F"}
    f, c = items["Flour F"], items["Chicken F"]
    assert [D(x["quantity"]) for x in f["daily"]] == flour_need  # 0.1 kg became 100 g
    assert [D(x["quantity"]) for x in c["daily"]] == chicken_need
    assert (f["runs_short_on"], f["shortfall"]) == (None, "0.000")
    assert c["runs_short_on"] == str(days[3])
    assert D(c["shortfall"]) == sum(chicken_need) - D(c["current_stock"])
    assert D(c["needed"]) == sum(chicken_need)
    names = [i["name"] for i in client.get(f"{API}/ml/ingredient-forecast", headers=admin).json()["items"]]
    assert names == ["Chicken F", "Flour F"]  # the ingredient that runs short comes first


def test_retraining_keeps_one_active_run_per_model(client, db, shop, admin):
    dish, sell = shop
    d = dish("Twice")
    for day in days_back(100):
        sell(day, d, REVENUE[day.weekday()])
    db.flush()
    first, second = post(client, admin, "sales-forecast"), post(client, admin, "sales-forecast")
    runs = client.get(f"{API}/ml/runs", params={"model_type": "sales_forecast"}, headers=admin).json()
    assert [(r["id"], r["is_active"]) for r in runs] == [(second["id"], True), (first["id"], False)]


def test_forecast_access(client, shop, admin, make_user, login):
    waiter = bearer(login(make_user("waiter")))
    for path in ("ml/sales-forecast", "ml/ingredient-forecast"):
        assert client.get(f"{API}/{path}", headers=waiter).status_code == 403
        assert client.post(f"{API}/{path}/train", headers=waiter).status_code == 403
        assert client.get(f"{API}/{path}").status_code == 401
