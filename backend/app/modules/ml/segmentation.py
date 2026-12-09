"""Dining-visit segmentation: KMeans over paid table visits (docs/PLAN.md section 8).

Customers are anonymous, so this groups VISITS, not people: the same person may land in different groups on
different days. Features per visit: spend (bill subtotal, before discount/service/VAT), portions ordered,
hour the table was opened, share of vegetarian portions, minutes at the table. Features are standardised, k is
chosen from 2..6 by silhouette score, and the groups are described from their averages. The silhouette is
reported with a plain verdict so weak structure is never presented as real customer types. The profiles live in
the run's metrics (no table of their own); the fitted scaler and KMeans are saved with joblib."""

import numpy as np
import pandas as pd
import sklearn
from sklearn.cluster import KMeans
from sklearn.metrics import silhouette_score
from sklearn.preprocessing import StandardScaler
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core import clock
from app.modules.billing.models import Bill, BillStatus
from app.modules.menu.models import MenuItem
from app.modules.ml.models import MLModelRun, RunStatus
from app.modules.ml.runs import save_artifact, train_run
from app.modules.orders.models import Order, OrderItem, OrderStatus
from app.modules.tables.models import DiningSession

MODEL_TYPE = "segmentation"
MIN_VISITS = 50
SILHOUETTE_SAMPLE = 2000  # scoring is quadratic in visits; a fixed random sample keeps training to seconds
SLOTS = (("Lunch", 0, 14.5), ("Afternoon", 14.5, 18), ("Dinner", 18, 24))  # by hour the table opened
K_RANGE = range(2, 7)
FEATURES = ["spend", "portions", "hour", "veg_share", "minutes"]
PARAMS = {"min_visits": MIN_VISITS, "k_range": [2, 6], "features": FEATURES, "n_init": 10, "random_state": 0,
          "silhouette_sample": SILHOUETTE_SAMPLE}


def train(db: Session) -> MLModelRun:
    return train_run(db, MODEL_TYPE, f"kmeans-sklearn-{sklearn.__version__}", PARAMS, lambda run: _fit(db, run))


def visits(db: Session) -> pd.DataFrame:
    """One row per paid, closed visit."""
    portions = func.sum(OrderItem.quantity)
    veg = func.coalesce(func.sum(OrderItem.quantity).filter(MenuItem.is_vegetarian), 0)
    rows = db.execute(
        select(DiningSession.opened_at, DiningSession.closed_at, Bill.subtotal, portions, veg)
        .join(Bill, Bill.session_id == DiningSession.id)
        .join(Order, Order.session_id == DiningSession.id)
        .join(OrderItem, OrderItem.order_id == Order.id)
        .join(MenuItem, MenuItem.id == OrderItem.menu_item_id)
        .where(Bill.status == BillStatus.PAID, Order.status == OrderStatus.COMPLETED,
               DiningSession.closed_at.is_not(None))
        .group_by(DiningSession.id, Bill.id)
    ).all()
    out = []
    for opened, closed, spend, n, v in rows:
        local = opened.astimezone(clock.TZ)
        out.append({"spend": float(spend), "portions": float(n), "hour": local.hour + local.minute / 60,
                    "veg_share": float(v) / float(n), "minutes": (closed - opened).total_seconds() / 60})
    return pd.DataFrame(out, columns=FEATURES)


def structure(silhouette: float) -> str:
    """Plain-language verdict on the silhouette score (Kaufman & Rousseeuw's rule of thumb)."""
    if silhouette > 0.5:
        return "clear"
    if silhouette >= 0.25:
        return "moderate"
    return "weak: the groups overlap heavily, treat them as a convenience, not as real types of visit"


def describe(profile: dict, overall: pd.Series) -> str:
    """A name from how the group's averages compare with all visits."""
    parts = [profile["main_slot"] if profile["main_slot_pct"] >= 50 else "Mixed times"]
    size = profile["avg_portions"] / overall["portions"]
    parts.append("large orders" if size > 1.3 else "small orders" if size < 0.75 else "average-sized orders")
    spend = profile["avg_spend"] / overall["spend"]
    parts.append("high spend" if spend > 1.3 else "low spend" if spend < 0.75 else "typical spend")
    if profile["veg_share_pct"] >= 70:
        parts.append("mostly vegetarian")
    elif profile["veg_share_pct"] <= 10:
        parts.append("hardly any vegetarian")
    return ", ".join(parts)


def _fit(db: Session, run: MLModelRun) -> None:
    df = visits(db)
    run.n_samples = len(df)
    run.metrics = {"visits": len(df)}
    if len(df) < MIN_VISITS:
        run.status = RunStatus.INSUFFICIENT_DATA
        run.notes = f"Needs at least {MIN_VISITS} paid visits; found {len(df)}."
        return
    opened = db.execute(select(func.min(DiningSession.opened_at), func.max(DiningSession.opened_at))).one()
    run.train_from, run.train_to = (t.astimezone(clock.TZ).date() for t in opened)

    scaler = StandardScaler().fit(df)
    X = scaler.transform(df)
    scores, models = {}, {}
    for k in K_RANGE:
        if k >= len(df):
            break
        models[k] = KMeans(n_clusters=k, n_init=PARAMS["n_init"], random_state=PARAMS["random_state"]).fit(X)
        scores[k] = float(silhouette_score(X, models[k].labels_, sample_size=min(len(df), SILHOUETTE_SAMPLE),
                                           random_state=PARAMS["random_state"]))
    best = max(scores, key=scores.get)
    labels = models[best].labels_

    overall = df.mean()
    profiles = []
    for c in range(best):
        g = df[labels == c]
        p = {"visits": len(g), "share_pct": round(100 * len(g) / len(df), 1), "avg_spend": round(g["spend"].mean(), 2),
             "avg_portions": round(g["portions"].mean(), 2), "avg_hour": round(g["hour"].mean(), 2),
             "veg_share_pct": round(100 * g["veg_share"].mean(), 1), "avg_minutes": round(g["minutes"].mean(), 1)}
        shares = {name: float(((g["hour"] >= lo) & (g["hour"] < hi)).mean()) for name, lo, hi in SLOTS}
        p["main_slot"] = max(shares, key=shares.get)
        p["main_slot_pct"] = round(100 * shares[p["main_slot"]], 1)
        p["label"] = describe(p, overall)
        profiles.append(p)
    profiles.sort(key=lambda p: (-p["visits"], p["avg_hour"]))
    for i, p in enumerate(profiles, 1):
        p["id"] = i
    run.status = RunStatus.SUCCESS
    run.metrics = {**run.metrics, "k": best, "silhouette": round(scores[best], 4), "structure": structure(scores[best]),
                    "silhouette_by_k": {str(k): round(v, 4) for k, v in scores.items()}, "segments": profiles,
                    "note": "Groups of visits, not of people: customers are anonymous."}
    db.flush()
    save_artifact(run, {"scaler": scaler, "kmeans": models[best], "features": FEATURES})
