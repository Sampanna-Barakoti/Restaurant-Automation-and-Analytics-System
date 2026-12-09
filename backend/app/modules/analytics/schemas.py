from datetime import date
from typing import Literal

from pydantic import BaseModel

from app.core.types import MoneyOut, QtyOut

Granularity = Literal["day", "week", "month"]


class VegSplit(BaseModel):
    items: int
    revenue: MoneyOut


class Summary(BaseModel):
    orders: int
    items_sold: int
    revenue: MoneyOut  # line totals: before discount, service charge and VAT
    ingredient_cost: MoneyOut
    gross_profit: MoneyOut
    gross_margin_pct: MoneyOut | None  # None when there is no revenue
    avg_order_value: MoneyOut | None
    veg: VegSplit
    non_veg: VegSplit
    uncosted_lines: int  # sold lines with no ledger cost (dish had no recipe): their profit is overstated
    # Period totals, not narrowed by the category/item filters:
    discounts: MoneyOut
    refunds: MoneyOut
    waste_cost: MoneyOut


class TrendPoint(BaseModel):
    period: date  # first day of the day/week (Monday)/month
    orders: int
    items_sold: int
    revenue: MoneyOut
    ingredient_cost: MoneyOut
    gross_profit: MoneyOut
    waste_cost: MoneyOut  # not narrowed by the category/item filters


class ItemStats(BaseModel):
    menu_item_id: int
    name: str
    category_id: int
    category_name: str
    is_vegetarian: bool
    quantity: int
    orders: int
    revenue: MoneyOut
    ingredient_cost: MoneyOut
    gross_profit: MoneyOut
    uncosted_lines: int


class CategoryStats(BaseModel):
    category_id: int
    category_name: str
    quantity: int
    veg_quantity: int
    revenue: MoneyOut
    ingredient_cost: MoneyOut
    gross_profit: MoneyOut


class IngredientStats(BaseModel):
    ingredient_id: int
    name: str
    unit: str
    used_qty: QtyOut  # by the period's completed orders
    used_cost: MoneyOut
    wasted_qty: QtyOut  # WASTE ledger rows in the period
    wasted_cost: MoneyOut
    current_stock: QtyOut
    min_stock_level: QtyOut
