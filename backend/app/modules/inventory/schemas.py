from decimal import Decimal

from pydantic import BaseModel, ConfigDict, Field

from app.core.types import MoneyOut, QtyOut, UnitCostOut


class UnitOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    code: str
    name: str
    dimension: str
    factor_to_base: Decimal


class IngredientOut(BaseModel):
    id: int
    name: str
    base_unit: str
    current_stock: QtyOut
    min_stock_level: QtyOut
    is_active: bool
    is_low_stock: bool
    latest_unit_cost: UnitCostOut | None  # per base unit, from the newest batch; null until first purchase


class IngredientCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    base_unit: str = Field(description="Base unit code: g, ml or pcs")
    min_stock_level: Decimal = Field(default=Decimal(0), ge=0, max_digits=14, decimal_places=3)


class IngredientUpdate(BaseModel):
    """base_unit is deliberately absent: changing it would silently rescale every recorded quantity."""

    name: str | None = Field(default=None, min_length=1, max_length=120)
    min_stock_level: Decimal | None = Field(default=None, ge=0, max_digits=14, decimal_places=3)
    is_active: bool | None = None


class RecipeLineIn(BaseModel):
    ingredient_id: int
    quantity: Decimal = Field(gt=0, max_digits=14, decimal_places=3)
    unit_code: str


class RecipeIn(BaseModel):
    lines: list[RecipeLineIn] = Field(max_length=50)


class RecipeLineOut(BaseModel):
    ingredient_id: int
    ingredient_name: str
    quantity: QtyOut
    unit_code: str
    base_quantity: QtyOut
    base_unit: str
    estimated_cost: MoneyOut | None


class RecipeOut(BaseModel):
    menu_item_id: int
    menu_item_name: str
    price: MoneyOut
    lines: list[RecipeLineOut]
    # Null when any ingredient has no purchase price yet (we don't guess).
    estimated_cost: MoneyOut | None
    estimated_gross_profit: MoneyOut | None
    estimated_margin_percent: MoneyOut | None
