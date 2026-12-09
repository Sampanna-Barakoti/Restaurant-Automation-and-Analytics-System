from datetime import datetime
from decimal import Decimal

from pydantic import BaseModel, Field, model_validator

from app.core.types import MoneyOut, QtyOut
from app.modules.waste.models import WasteReason, WasteType

R = WasteReason
INGREDIENT_REASONS = {R.EXPIRED, R.SPOILED, R.DROPPED, R.OTHER}
FOOD_REASONS = {R.OVERCOOKED, R.DROPPED, R.CUSTOMER_RETURN, R.SPOILED, R.OTHER}


class WasteIn(BaseModel):
    """Ingredient waste: ingredient_id + quantity in unit_code (optionally from one batch).
    Food waste: menu_item_id + quantity in portions; its recipe is taken from stock."""
    waste_type: WasteType
    ingredient_id: int | None = None
    batch_id: int | None = None
    menu_item_id: int | None = None
    quantity: Decimal = Field(gt=0, max_digits=14, decimal_places=3)
    unit_code: str | None = None
    reason: WasteReason
    note: str | None = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def _shape(self):
        if self.waste_type == WasteType.INGREDIENT:
            if self.ingredient_id is None or self.unit_code is None or self.menu_item_id is not None:
                raise ValueError("Ingredient waste needs ingredient_id and unit_code (and no menu_item_id)")
            if self.reason not in INGREDIENT_REASONS:
                raise ValueError(f"Reason must be one of: {', '.join(sorted(r.value for r in INGREDIENT_REASONS))}")
        else:
            if self.menu_item_id is None or self.ingredient_id is not None or self.batch_id is not None:
                raise ValueError("Food waste needs menu_item_id (and no ingredient or batch)")
            if self.quantity != self.quantity.to_integral_value():
                raise ValueError("Food waste is counted in whole portions")
            if self.reason not in FOOD_REASONS:
                raise ValueError(f"Reason must be one of: {', '.join(sorted(r.value for r in FOOD_REASONS))}")
        return self


class WasteOut(BaseModel):
    id: int
    waste_type: WasteType
    item_id: int  # ingredient or menu item
    item_name: str
    quantity: QtyOut
    unit: str  # "portions" for food
    reason: WasteReason
    cost: MoneyOut
    note: str | None
    order_item_id: int | None
    recorded_by_name: str | None
    recorded_at: datetime


class ReasonTotal(BaseModel):
    reason: WasteReason
    records: int
    cost: MoneyOut


class ItemTotal(BaseModel):
    waste_type: WasteType
    item_name: str
    records: int
    cost: MoneyOut


class WasteSummary(BaseModel):
    total_cost: MoneyOut
    records: int
    food_cost: MoneyOut
    ingredient_cost: MoneyOut
    by_reason: list[ReasonTotal]
    top_items: list[ItemTotal]  # by cost, at most 10
