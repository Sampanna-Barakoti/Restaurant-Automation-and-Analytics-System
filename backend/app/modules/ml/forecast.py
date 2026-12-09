"""Sales and ingredient-demand forecasting (docs/PLAN.md section 8).

Both forecast the next HORIZON days from completed orders, one row per local day, and are judged the same way:
  * Features are the series' own values 7, 14, 21 and 28 days back, the mean of the week ending 7 days ago,
    and the weekday. Nothing newer than 7 days is used, so every forecast day (today .. today+6) is predicted
    from real data only, and the hold-out test below measures exactly what is forecast.
  * Time-based split: the last TEST_DAYS days of history are the test set; the model never sees them in training
    (nothing is shuffled across time). MAE and RMSE are recorded for the model and for a seasonal-naive baseline
    ("same weekday last week").
  * The model is used only if its test MAE is strictly lower than the baseline's; otherwise the baseline is the
    forecast and the run says so. Then the chosen model is refitted on all history and saved with joblib.
Today's unfinished day is never part of the history."""

from datetime import date, timedelta
from decimal import ROUND_HALF_UP, Decimal

import numpy as np
import pandas as pd
import sklearn
from sklearn.ensemble import RandomForestRegressor
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core import clock
from app.core.config import settings
from app.modules.inventory.models import Ingredient
from app.modules.inventory.service import to_base, units_by_code
from app.modules.menu.models import RecipeIngredient
from app.modules.ml.models import Granularity, IngredientForecast, MLModelRun, RunStatus, SalesForecast
from app.modules.ml.runs import save_artifact, train_run
from app.modules.orders.models import Order, OrderItem, OrderStatus

HORIZON = 7
TEST_DAYS = 28
MIN_DAYS = 84  # 28 lost to the longest lag + 28 test + 28 to train on
LAGS = (7, 14, 21, 28)
RF = {"n_estimators": 200, "min_samples_leaf": 2, "random_state": 0, "n_jobs": 1}
CENT, MILLI = Decimal("0.01"), Decimal("0.001")
SALES, INGREDIENTS = "sales_forecast", "ingredient_forecast"


def _version() -> str:
    return f"random-forest-sklearn-{sklearn.__version__}"


def _params() -> dict:
    return {"horizon_days": HORIZON, "test_days": TEST_DAYS, "min_days": MIN_DAYS, "lags": list(LAGS), **RF}


# --- data ---------------------------------------------------------------------------------------------------

def _local_day(col):
    return func.date_trunc("day", func.timezone(settings.restaurant_tz, col))


def history_span(db: Session) -> tuple[date, date] | None:
    """First local day with a completed order, to yesterday. None when there are none."""
    first = db.scalar(select(func.min(Order.created_at)).where(Order.status == OrderStatus.COMPLETED))
    last = clock.today() - timedelta(days=1)
    if first is None or first.astimezone(clock.TZ).date() > last:
        return None
    return first.astimezone(clock.TZ).date(), last


def daily_revenue(db: Session, first: date, last: date) -> pd.Series:
    """Revenue per local day (line totals of completed orders, as in the analytics), zero-filled."""
    start, end = clock.day_range(first, last)
    day = _local_day(Order.created_at)
    rows = db.execute(
        select(day, func.sum(OrderItem.quantity * OrderItem.unit_price))
        .join(Order, Order.id == OrderItem.order_id)
        .where(Order.status == OrderStatus.COMPLETED, Order.created_at >= start, Order.created_at < end)
        .group_by(day)
    ).all()
    s = pd.Series({pd.Timestamp(d.date()): float(v) for d, v in rows}, dtype=float)
    return s.reindex(pd.date_range(first, last), fill_value=0.0)


def daily_dish_portions(db: Session, first: date, last: date) -> pd.DataFrame:
    """Portions per local day (rows) per dish (columns), zero-filled."""
    start, end = clock.day_range(first, last)
    day = _local_day(Order.created_at)
    rows = db.execute(
        select(day, OrderItem.menu_item_id, func.sum(OrderItem.quantity))
        .join(Order, Order.id == OrderItem.order_id)
        .where(Order.status == OrderStatus.COMPLETED, Order.created_at >= start, Order.created_at < end)
        .group_by(day, OrderItem.menu_item_id)
    ).all()
    df = pd.DataFrame(rows, columns=["day", "dish", "qty"])
    df["day"] = pd.to_datetime(df["day"]).dt.normalize()
    return df.pivot_table(index="day", columns="dish", values="qty", aggfunc="sum", fill_value=0.0).astype(float) \
        .reindex(pd.date_range(first, last), fill_value=0.0)


# --- features and scoring -----------------------------------------------------------------------------------

def features(y: pd.Series) -> pd.DataFrame:
    """Columns known 7+ days ahead. `y` is indexed by consecutive days and may end with NaN (the future)."""
    f = pd.DataFrame({f"lag{k}": y.shift(k) for k in LAGS})
    f["mean7"] = y.shift(7).rolling(7).mean()
    f["dow"] = y.index.day_of_week
    return f


def mae_rmse(actual, predicted) -> tuple[float, float]:
    err = np.asarray(actual, dtype=float) - np.asarray(predicted, dtype=float)
    return float(np.abs(err).mean()), float(np.sqrt((err**2).mean()))


def _score(X: pd.DataFrame, y: pd.Series, test: pd.Series) -> dict:
    """Fit on the rows before the test period and compare with the baseline on the test period."""
    model = RandomForestRegressor(**RF).fit(X[~test], y[~test])
    pred = model.predict(X[test])
    actual, naive = y[test].to_numpy(), X.loc[test, "lag7"].to_numpy()
    m_mae, m_rmse = mae_rmse(actual, pred)
    b_mae, b_rmse = mae_rmse(actual, naive)
    return {"model_mae": m_mae, "model_rmse": m_rmse, "baseline_mae": b_mae, "baseline_rmse": b_rmse,
            "beats_baseline": m_mae < b_mae, "test_rows": int(test.sum()), "train_rows": int((~test).sum()),
            "_resid_model": actual - pred, "_resid_baseline": actual - naive}


def _public(scores: dict) -> dict:
    out = {k: (round(v, 4) if isinstance(v, float) else v) for k, v in scores.items() if not k.startswith("_")}
    out["method"] = "model" if scores["beats_baseline"] else "baseline"
    out["improvement_pct"] = (round(100 * (1 - scores["model_mae"] / scores["baseline_mae"]), 1)
                              if scores["baseline_mae"] else None)
    return out


def _too_short(run: MLModelRun, days: int) -> bool:
    if days >= MIN_DAYS:
        return False
    run.status = RunStatus.INSUFFICIENT_DATA
    run.notes = f"Needs at least {MIN_DAYS} days of history ({MIN_DAYS // 7} weeks); found {days}."
    return True


# --- sales --------------------------------------------------------------------------------------------------

def train_sales(db: Session) -> MLModelRun:
    return train_run(db, SALES, _version(), _params(), lambda run: _fit_sales(db, run))


def _fit_sales(db: Session, run: MLModelRun) -> None:
    span = history_span(db)
    days = (span[1] - span[0]).days + 1 if span else 0
    if span:
        run.train_from, run.train_to = span
    run.n_samples = days
    if _too_short(run, days):
        return
    first, last = span
    y = daily_revenue(db, first, last)
    full = y.reindex(pd.date_range(first, last + timedelta(days=HORIZON)))  # the future is NaN
    X = features(full)
    rows = X.loc[:pd.Timestamp(last)].dropna()
    target = y.loc[rows.index]
    test = pd.Series(rows.index > pd.Timestamp(last) - pd.Timedelta(days=TEST_DAYS), index=rows.index)
    scores = _score(rows, target, test)
    ahead = X.loc[pd.Timestamp(last) + pd.Timedelta(days=1):]
    if scores["beats_baseline"]:
        model = RandomForestRegressor(**RF).fit(rows, target)  # refit on everything for the real forecast
        pred, resid = model.predict(ahead), scores["_resid_model"]
    else:
        model, pred, resid = None, ahead["lag7"].to_numpy(), scores["_resid_baseline"]
    lo, hi = np.percentile(resid, [10, 90])  # the test errors give the range
    run.status = RunStatus.SUCCESS
    run.metrics = _public(scores)
    db.flush()
    for d, p in zip(ahead.index, pred):
        p = max(0.0, float(p))
        db.add(SalesForecast(model_run_id=run.id, granularity=Granularity.DAY, period_start=d.date(),
                             predicted_revenue=_money(p), lower_bound=_money(max(0.0, p + lo)),
                             upper_bound=_money(p + hi)))
    if model is not None:
        save_artifact(run, {"model": model, "features": list(rows.columns)})


def _money(x: float) -> Decimal:
    return Decimal(str(round(x, 2))).quantize(CENT, ROUND_HALF_UP)


# --- ingredient demand --------------------------------------------------------------------------------------

def train_ingredients(db: Session) -> MLModelRun:
    return train_run(db, INGREDIENTS, _version(), _params(), lambda run: _fit_ingredients(db, run))


def _panel(portions: pd.DataFrame, last: date, train_until: pd.Timestamp) -> pd.DataFrame:
    """One row per (dish, day), the day's features plus the dish's average over days before `train_until`."""
    parts = []
    index = pd.date_range(portions.index[0], pd.Timestamp(last) + pd.Timedelta(days=HORIZON))
    for dish in portions.columns:
        y = portions[dish].reindex(index)
        f = features(y)
        f["dish_mean"] = float(y[y.index < train_until].mean())
        f["y"] = y
        f["dish"] = dish
        parts.append(f)
    return pd.concat(parts).reset_index(names="day")


def _fit_ingredients(db: Session, run: MLModelRun) -> None:
    span = history_span(db)
    days = (span[1] - span[0]).days + 1 if span else 0
    if span:
        run.train_from, run.train_to = span
    run.n_samples = days
    if _too_short(run, days):
        return
    first, last = span
    portions = daily_dish_portions(db, first, last)
    portions = portions.loc[:, portions.tail(TEST_DAYS).sum() > 0]  # dishes still being sold
    if portions.empty:
        run.status, run.notes = RunStatus.INSUFFICIENT_DATA, "No dish was ordered in the last four weeks."
        return
    last_ts = pd.Timestamp(last)
    test_start = last_ts - pd.Timedelta(days=TEST_DAYS - 1)
    cols = [*features(pd.Series(0.0, index=pd.date_range("2000-01-01", periods=2))).columns, "dish_mean"]

    # Evaluation: the dish averages come from before the test period only.
    ev = _panel(portions, last, test_start)
    ev = ev[ev["day"] <= last_ts].dropna(subset=[*cols, "y"])
    scores = _score(ev[cols], ev["y"], ev["day"] >= test_start)

    # Final model and forecast: everything up to yesterday.
    fin = _panel(portions, last, last_ts + pd.Timedelta(days=1))
    hist = fin[fin["day"] <= last_ts].dropna(subset=[*cols, "y"])
    ahead = fin[fin["day"] > last_ts].copy()
    if scores["beats_baseline"]:
        model = RandomForestRegressor(**RF).fit(hist[cols], hist["y"])
        ahead["pred"] = model.predict(ahead[cols])
    else:
        model, ahead["pred"] = None, ahead["lag7"]
    ahead["pred"] = ahead["pred"].clip(lower=0)

    recipes = db.execute(select(RecipeIngredient, Ingredient)
                         .join(Ingredient, Ingredient.id == RecipeIngredient.ingredient_id)
                         .where(RecipeIngredient.menu_item_id.in_([int(d) for d in portions.columns]))).all()
    units = units_by_code(db)
    needs: dict[tuple[int, date], Decimal] = {}
    for r, ing in recipes:
        per_portion = to_base(r.quantity, units[r.unit_code], units[ing.base_unit])
        for day, p in ahead.loc[ahead["dish"] == r.menu_item_id, ["day", "pred"]].itertuples(index=False):
            key = (ing.id, day.date())
            needs[key] = needs.get(key, Decimal(0)) + Decimal(str(round(p, 6))) * per_portion
    run.status = RunStatus.SUCCESS
    run.metrics = {**_public(scores), "dishes": int(portions.shape[1]),
                   "dishes_without_recipe": int(portions.shape[1] - len({r.menu_item_id for r, _ in recipes})),
                   "unit": "portions per dish per day"}
    db.flush()
    db.add_all(IngredientForecast(model_run_id=run.id, ingredient_id=i, period_start=d,
                                  predicted_quantity=q.quantize(MILLI, ROUND_HALF_UP))
               for (i, d), q in needs.items())
    if model is not None:
        save_artifact(run, {"model": model, "features": cols})
