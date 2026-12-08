from datetime import date
from decimal import Decimal
from enum import StrEnum

from sqlalchemy import Date, ForeignKey, Index, Integer, String, Text, UniqueConstraint
from sqlalchemy.dialects.postgresql import ARRAY, JSONB
from sqlalchemy.orm import Mapped, mapped_column

from app.core.db import Base, CreatedAt, IntPK, Money, Qty, str_enum


class DataSource(StrEnum):
    REAL = "real"
    DEMO = "demo"


class RunStatus(StrEnum):
    SUCCESS = "success"
    FAILED = "failed"
    INSUFFICIENT_DATA = "insufficient_data"


class Granularity(StrEnum):
    DAY = "day"
    WEEK = "week"
    MONTH = "month"


class MLModelRun(Base):
    __tablename__ = "ml_model_runs"
    __table_args__ = (Index("ix_ml_model_runs_type_active", "model_type", "is_active"),)

    id: Mapped[IntPK]
    model_type: Mapped[str] = mapped_column(String(40))  # sales_forecast, ingredient_forecast, basket, segmentation
    version: Mapped[str] = mapped_column(String(40))
    data_source: Mapped[DataSource] = mapped_column(str_enum(DataSource))
    status: Mapped[RunStatus] = mapped_column(str_enum(RunStatus))
    trained_at: Mapped[CreatedAt]
    train_from: Mapped[date | None] = mapped_column(Date)
    train_to: Mapped[date | None] = mapped_column(Date)
    n_samples: Mapped[int] = mapped_column(default=0)
    metrics: Mapped[dict] = mapped_column(JSONB, default=dict)
    params: Mapped[dict] = mapped_column(JSONB, default=dict)
    artifact_path: Mapped[str | None] = mapped_column(String(255))
    is_active: Mapped[bool] = mapped_column(default=False)
    notes: Mapped[str | None] = mapped_column(Text)


class SalesForecast(Base):
    __tablename__ = "sales_forecasts"
    __table_args__ = (UniqueConstraint("model_run_id", "granularity", "period_start"),)

    id: Mapped[IntPK]
    model_run_id: Mapped[int] = mapped_column(ForeignKey("ml_model_runs.id", ondelete="CASCADE"))
    granularity: Mapped[Granularity] = mapped_column(str_enum(Granularity))
    period_start: Mapped[date] = mapped_column(Date)
    predicted_revenue: Mapped[Money]
    lower_bound: Mapped[Money | None]
    upper_bound: Mapped[Money | None]


class IngredientForecast(Base):
    __tablename__ = "ingredient_forecasts"
    __table_args__ = (UniqueConstraint("model_run_id", "ingredient_id", "period_start"),)

    id: Mapped[IntPK]
    model_run_id: Mapped[int] = mapped_column(ForeignKey("ml_model_runs.id", ondelete="CASCADE"))
    ingredient_id: Mapped[int] = mapped_column(ForeignKey("ingredients.id"))
    period_start: Mapped[date] = mapped_column(Date)
    predicted_quantity: Mapped[Qty]  # ingredient base unit


class AssociationRule(Base):
    """Apriori output; also serves as the stored recommendation records."""

    __tablename__ = "association_rules"

    id: Mapped[IntPK]
    model_run_id: Mapped[int] = mapped_column(ForeignKey("ml_model_runs.id", ondelete="CASCADE"), index=True)
    antecedents: Mapped[list[int]] = mapped_column(ARRAY(Integer))  # menu_item ids
    consequents: Mapped[list[int]] = mapped_column(ARRAY(Integer))
    support: Mapped[float]
    confidence: Mapped[float]
    lift: Mapped[float]
