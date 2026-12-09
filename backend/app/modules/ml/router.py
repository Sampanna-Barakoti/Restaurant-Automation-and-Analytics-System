"""Model training and results (admin) plus the recommendations the order screens use."""

from typing import Annotated

from datetime import timedelta
from decimal import Decimal

from fastapi import APIRouter, Query
from sqlalchemy import select

from app.core import clock
from app.core.deps import DB, AdminUser, CustomerSession, StaffUser
from app.modules.inventory.models import Ingredient
from app.modules.menu.models import MenuItem
from app.modules.ml import basket
from app.modules.ml import runs as runs_
from app.modules.ml.models import AssociationRule, IngredientForecast, MLModelRun, SalesForecast
from app.modules.ml.schemas import (
    BasketOut, DayQty, DayValue, ForecastDay, IngredientForecastOut, IngredientNeed, RecommendationOut, RuleOut,
    RunOut, SalesForecastOut, SegmentationOut, SegmentOut,
)

router = APIRouter(tags=["ml"])
Cart = Annotated[list[int], Query(max_length=50)]


@router.post("/ml/basket/train", response_model=RunOut)
def train_basket(db: DB, _: AdminUser):
    """Retrains on all completed orders. Takes a few seconds; the response is the run record,
    whose status says success, insufficient_data or failed."""
    return basket.train(db)


@router.get("/ml/runs", response_model=list[RunOut])
def runs(db: DB, _: AdminUser, model_type: str | None = None, limit: Annotated[int, Query(ge=1, le=100)] = 20):
    q = select(MLModelRun).order_by(MLModelRun.trained_at.desc(), MLModelRun.id.desc()).limit(limit)
    if model_type:
        q = q.where(MLModelRun.model_type == model_type)
    return list(db.scalars(q))


@router.get("/ml/basket", response_model=BasketOut)
def basket_results(db: DB, _: AdminUser, limit: Annotated[int, Query(ge=1, le=500)] = 100):
    active = basket.active_run(db)
    latest = runs_.latest_run(db, basket.MODEL_TYPE)
    rules = []
    if active:
        found = list(db.scalars(select(AssociationRule).where(AssociationRule.model_run_id == active.id)
                                .order_by(AssociationRule.lift.desc(), AssociationRule.confidence.desc())
                                .limit(limit)))
        names = dict(db.execute(select(MenuItem.id, MenuItem.name)).all())
        rules = [RuleOut(antecedents=[names.get(i, f"#{i}") for i in r.antecedents],
                         consequents=[names.get(i, f"#{i}") for i in r.consequents],
                         support=r.support, confidence=r.confidence, lift=r.lift) for r in found]
    return BasketOut(run=active, last_attempt=latest, rules=rules)


@router.get("/recommendations", response_model=list[RecommendationOut])
def staff_recommendations(db: DB, _: StaffUser, items: Cart = [], limit: Annotated[int, Query(ge=1, le=10)] = 3):
    """For the waiter's order editor: dishes that often go with `items` (menu item ids)."""
    return basket.recommend(db, items, limit)


@router.get("/customer/recommendations", response_model=list[RecommendationOut])
def customer_recommendations(db: DB, _: CustomerSession, items: Cart = [],
                             limit: Annotated[int, Query(ge=1, le=10)] = 3):
    """For the customer's cart: "goes well with". Empty until the admin has trained the model."""
    return basket.recommend(db, items, limit)


@router.post("/ml/sales-forecast/train", response_model=RunOut)
def train_sales_forecast(db: DB, _: AdminUser):
    from app.modules.ml import forecast  # heavy imports: only when needed

    """Retrains on all completed orders (a few seconds). The run says success, insufficient_data or failed."""
    return forecast.train_sales(db)


@router.get("/ml/sales-forecast", response_model=SalesForecastOut)
def sales_forecast(db: DB, _: AdminUser):
    from app.modules.ml import forecast

    run = runs_.active_run(db, forecast.SALES)
    rows = []
    if run:
        rows = db.scalars(select(SalesForecast).where(SalesForecast.model_run_id == run.id)
                          .order_by(SalesForecast.period_start))
    span = forecast.history_span(db)
    history = []
    if span:
        recent = forecast.daily_revenue(db, max(span[0], span[1] - timedelta(days=forecast.TEST_DAYS - 1)), span[1])
        history = [DayValue(day=d.date(), value=Decimal(str(round(v, 2)))) for d, v in recent.items()]
    return SalesForecastOut(
        run=run, last_attempt=runs_.latest_run(db, forecast.SALES), history=history,
        forecast=[ForecastDay(day=r.period_start, predicted=r.predicted_revenue, lower=r.lower_bound,
                              upper=r.upper_bound) for r in rows])


@router.post("/ml/ingredient-forecast/train", response_model=RunOut)
def train_ingredient_forecast(db: DB, _: AdminUser):
    from app.modules.ml import forecast

    return forecast.train_ingredients(db)


@router.get("/ml/ingredient-forecast", response_model=IngredientForecastOut)
def ingredient_forecast(db: DB, _: AdminUser):
    from app.modules.ml import forecast

    """Forecast use per ingredient over the coming days, against what is in stock now: the reorder list."""
    run = runs_.active_run(db, forecast.INGREDIENTS)
    items = []
    if run:
        today = clock.today()
        rows = db.execute(select(IngredientForecast, Ingredient)
                          .join(Ingredient, Ingredient.id == IngredientForecast.ingredient_id)
                          .where(IngredientForecast.model_run_id == run.id, IngredientForecast.period_start >= today)
                          .order_by(IngredientForecast.ingredient_id, IngredientForecast.period_start)).all()
        by_ing: dict[int, tuple[Ingredient, list[IngredientForecast]]] = {}
        for f, ing in rows:
            by_ing.setdefault(ing.id, (ing, []))[1].append(f)
        for ing, days in by_ing.values():
            total, short_on, running = Decimal(0), None, Decimal(0)
            for f in days:
                running += f.predicted_quantity
                if short_on is None and running > ing.current_stock:
                    short_on = f.period_start
                total = running
            items.append(IngredientNeed(
                ingredient_id=ing.id, name=ing.name, unit=ing.base_unit, current_stock=ing.current_stock,
                needed=total, daily=[DayQty(day=f.period_start, quantity=f.predicted_quantity) for f in days],
                runs_short_on=short_on, shortfall=max(Decimal(0), total - ing.current_stock)))
        items.sort(key=lambda i: (i.runs_short_on is None, i.runs_short_on or today, -i.needed, i.name))
    return IngredientForecastOut(run=run, last_attempt=runs_.latest_run(db, forecast.INGREDIENTS), items=items)


@router.post("/ml/segmentation/train", response_model=RunOut)
def train_segmentation(db: DB, _: AdminUser):
    from app.modules.ml import segmentation

    return segmentation.train(db)


@router.get("/ml/segmentation", response_model=SegmentationOut)
def segmentation_results(db: DB, _: AdminUser):
    from app.modules.ml import segmentation

    """Groups of dining visits (not of people) from the active run, biggest first."""
    run = runs_.active_run(db, segmentation.MODEL_TYPE)
    return SegmentationOut(
        run=run, last_attempt=runs_.latest_run(db, segmentation.MODEL_TYPE),
        structure=run.metrics.get("structure") if run else None,
        segments=[SegmentOut(**s) for s in run.metrics.get("segments", [])] if run else [])
