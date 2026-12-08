from datetime import date
from decimal import Decimal
from enum import StrEnum

from sqlalchemy import BigInteger, CheckConstraint, Date, ForeignKey, Index, Numeric, String, Text, text
from sqlalchemy.orm import Mapped, mapped_column

from app.core.db import Base, CreatedAt, IntPK, Qty, UnitCost, str_enum


class UnitDimension(StrEnum):
    MASS = "mass"
    VOLUME = "volume"
    COUNT = "count"


class MovementType(StrEnum):
    PURCHASE = "purchase"
    CONSUMPTION = "consumption"
    WASTE = "waste"
    ADJUSTMENT = "adjustment"
    REVERSAL = "reversal"


class AdjustmentReason(StrEnum):
    STOCK_COUNT = "stock_count"
    CORRECTION = "correction"
    OTHER = "other"


class Unit(Base):
    __tablename__ = "units"

    code: Mapped[str] = mapped_column(String(10), primary_key=True)  # g, kg, ml, l, pcs
    name: Mapped[str] = mapped_column(String(30))
    dimension: Mapped[UnitDimension] = mapped_column(str_enum(UnitDimension))
    factor_to_base: Mapped[Decimal] = mapped_column(Numeric(14, 6))  # kg -> 1000 (base g)


class Ingredient(Base):
    __tablename__ = "ingredients"
    __table_args__ = (
        CheckConstraint("current_stock >= 0", name="stock_non_negative"),
        CheckConstraint("min_stock_level >= 0", name="min_stock_non_negative"),
    )

    id: Mapped[IntPK]
    name: Mapped[str] = mapped_column(String(120), unique=True)
    base_unit: Mapped[str] = mapped_column(ForeignKey("units.code"))  # stock always held in this unit
    # Cached sum of stock_movements.quantity; only ever changed in the same transaction as a ledger row.
    current_stock: Mapped[Qty] = mapped_column(default=Decimal(0))
    min_stock_level: Mapped[Qty] = mapped_column(default=Decimal(0))
    is_active: Mapped[bool] = mapped_column(default=True)
    created_at: Mapped[CreatedAt]


class StockBatch(Base):
    __tablename__ = "stock_batches"
    __table_args__ = (
        CheckConstraint("received_qty > 0", name="received_positive"),
        CheckConstraint("remaining_qty >= 0 AND remaining_qty <= received_qty", name="remaining_in_range"),
        CheckConstraint("unit_cost >= 0", name="cost_non_negative"),
        # FEFO lookup: open batches of an ingredient by earliest expiry.
        Index(
            "ix_stock_batches_open_fefo",
            "ingredient_id",
            "expiry_date",
            postgresql_where=text("remaining_qty > 0"),
        ),
    )

    id: Mapped[IntPK]
    ingredient_id: Mapped[int] = mapped_column(ForeignKey("ingredients.id"))
    purchase_order_item_id: Mapped[int | None] = mapped_column(
        ForeignKey("purchase_order_items.id"), unique=True
    )
    batch_code: Mapped[str | None] = mapped_column(String(60))
    received_qty: Mapped[Qty]  # base unit
    remaining_qty: Mapped[Qty]  # base unit
    unit_cost: Mapped[UnitCost]  # per base unit
    received_at: Mapped[CreatedAt]
    expiry_date: Mapped[date | None] = mapped_column(Date)


class StockAdjustment(Base):
    __tablename__ = "stock_adjustments"
    __table_args__ = (CheckConstraint("quantity_delta <> 0", name="delta_non_zero"),)

    id: Mapped[IntPK]
    ingredient_id: Mapped[int] = mapped_column(ForeignKey("ingredients.id"), index=True)
    quantity_delta: Mapped[Qty]  # base unit, signed
    reason: Mapped[AdjustmentReason] = mapped_column(str_enum(AdjustmentReason))
    note: Mapped[str | None] = mapped_column(Text)
    created_by_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[CreatedAt]


class StockMovement(Base):
    """Append-only stock ledger. Never updated or deleted; corrections are new rows."""

    __tablename__ = "stock_movements"
    __table_args__ = (
        CheckConstraint("quantity <> 0", name="quantity_non_zero"),
        Index("ix_stock_movements_ingredient_time", "ingredient_id", "created_at"),
        Index("ix_stock_movements_type_time", "movement_type", "created_at"),
    )

    id: Mapped[int] = mapped_column(BigInteger, primary_key=True)
    ingredient_id: Mapped[int] = mapped_column(ForeignKey("ingredients.id"))
    batch_id: Mapped[int | None] = mapped_column(ForeignKey("stock_batches.id"))
    movement_type: Mapped[MovementType] = mapped_column(str_enum(MovementType))
    quantity: Mapped[Qty]  # base unit; + into stock, - out of stock
    unit_cost: Mapped[UnitCost]
    order_item_id: Mapped[int | None] = mapped_column(ForeignKey("order_items.id"), index=True)
    waste_record_id: Mapped[int | None] = mapped_column(ForeignKey("waste_records.id"), index=True)
    adjustment_id: Mapped[int | None] = mapped_column(ForeignKey("stock_adjustments.id"))
    purchase_order_item_id: Mapped[int | None] = mapped_column(ForeignKey("purchase_order_items.id"))
    note: Mapped[str | None] = mapped_column(Text)
    created_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[CreatedAt]
