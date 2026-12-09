from datetime import date, datetime

from pydantic import BaseModel

from app.core.types import MoneyOut, QtyOut
from app.modules.ml.models import DataSource, RunStatus


class RunOut(BaseModel):
    """One training run of any model type."""

    id: int
    model_type: str
    version: str
    data_source: DataSource  # 'demo' results are labelled DEMO DATA in the app
    status: RunStatus
    trained_at: datetime
    train_from: date | None
    train_to: date | None
    n_samples: int
    metrics: dict
    params: dict
    is_active: bool
    notes: str | None

    model_config = {"from_attributes": True}


class RuleOut(BaseModel):
    antecedents: list[str]  # dish names
    consequents: list[str]
    support: float
    confidence: float
    lift: float


class BasketOut(BaseModel):
    run: RunOut | None  # the active run (rules shown come from it)
    last_attempt: RunOut | None  # newest run, which may have failed or lacked data
    rules: list[RuleOut]


class RecommendationOut(BaseModel):
    menu_item_id: int
    name: str
    price: MoneyOut
    is_vegetarian: bool
    image_url: str | None
    because: list[str]  # the dishes already ordered that point to this one
    confidence: float
    lift: float


class SegmentOut(BaseModel):
    id: int
    label: str
    visits: int
    share_pct: float
    avg_spend: MoneyOut
    avg_portions: float
    avg_hour: float  # average hour the table was opened, e.g. 19.5 = 19:30 (a mix of slots gives a misleading average)
    main_slot: str  # Lunch (before 14:30), Afternoon (before 18:00) or Dinner: where most of the group's visits fall
    main_slot_pct: float
    veg_share_pct: float
    avg_minutes: float


class SegmentationOut(BaseModel):
    run: RunOut | None
    last_attempt: RunOut | None
    structure: str | None  # "clear", "moderate" or a warning that the groups overlap
    segments: list[SegmentOut]


class DayValue(BaseModel):
    day: date
    value: MoneyOut


class ForecastDay(BaseModel):
    day: date
    predicted: MoneyOut
    lower: MoneyOut
    upper: MoneyOut


class SalesForecastOut(BaseModel):
    run: RunOut | None  # the active run the forecast comes from
    last_attempt: RunOut | None
    history: list[DayValue]  # actual revenue, last 28 days
    forecast: list[ForecastDay]  # run.metrics["method"] says whether this is the model or the baseline


class DayQty(BaseModel):
    day: date
    quantity: QtyOut


class IngredientNeed(BaseModel):
    ingredient_id: int
    name: str
    unit: str  # base unit
    current_stock: QtyOut
    needed: QtyOut  # forecast use over the days still ahead
    daily: list[DayQty]
    runs_short_on: date | None  # first day the forecast use outruns current stock (open purchase orders not counted)
    shortfall: QtyOut  # 0 when stock covers it


class IngredientForecastOut(BaseModel):
    run: RunOut | None
    last_attempt: RunOut | None
    items: list[IngredientNeed]
