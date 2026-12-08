from decimal import Decimal
from enum import StrEnum

from sqlalchemy import CheckConstraint, ForeignKey, Index, Text
from sqlalchemy.orm import Mapped, mapped_column

from app.core.db import Base, CreatedAt, IntPK, Money, Qty, str_enum


class WasteType(StrEnum):
    INGREDIENT = "ingredient"
    FOOD = "food"


class WasteReason(StrEnum):
    EXPIRED = "expired"
    SPOILED = "spoiled"
    OVERCOOKED = "overcooked"
    DROPPED = "dropped"
    CUSTOMER_RETURN = "customer_return"
    CANCELLED_AFTER_PREP = "cancelled_after_prep"
    OTHER = "other"


class WasteRecord(Base):
    __tablename__ = "waste_records"
    __table_args__ = (
        CheckConstraint("quantity > 0", name="quantity_positive"),
        CheckConstraint(
            "(waste_type = 'ingredient' AND ingredient_id IS NOT NULL AND menu_item_id IS NULL)"
            " OR (waste_type = 'food' AND menu_item_id IS NOT NULL AND ingredient_id IS NULL)",
            name="target_matches_type",
        ),
        Index("ix_waste_records_recorded_at", "recorded_at"),
    )

    id: Mapped[IntPK]
    waste_type: Mapped[WasteType] = mapped_column(str_enum(WasteType))
    ingredient_id: Mapped[int | None] = mapped_column(ForeignKey("ingredients.id"))
    menu_item_id: Mapped[int | None] = mapped_column(ForeignKey("menu_items.id"))
    batch_id: Mapped[int | None] = mapped_column(ForeignKey("stock_batches.id"))
    order_item_id: Mapped[int | None] = mapped_column(ForeignKey("order_items.id"))
    quantity: Mapped[Qty]  # ingredient: in unit_code; food: portions
    unit_code: Mapped[str | None] = mapped_column(ForeignKey("units.code"))  # null for food portions
    reason: Mapped[WasteReason] = mapped_column(str_enum(WasteReason))
    cost: Mapped[Money] = mapped_column(default=Decimal(0))  # sum of the ledger rows it caused
    note: Mapped[str | None] = mapped_column(Text)
    recorded_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"))
    recorded_at: Mapped[CreatedAt]
