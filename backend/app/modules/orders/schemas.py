from datetime import datetime

from pydantic import BaseModel, Field

from app.core.types import MoneyOut
from app.modules.orders.models import OrderSource, OrderStatus


class OrderLineIn(BaseModel):
    menu_item_id: int
    quantity: int = Field(ge=1, le=50)
    special_instructions: str | None = Field(default=None, max_length=300)


class OrderCreate(BaseModel):
    items: list[OrderLineIn] = Field(min_length=1, max_length=30)
    special_instructions: str | None = Field(default=None, max_length=500)


class CancelIn(BaseModel):
    reason: str | None = Field(default=None, max_length=300)


class OrderLineOut(BaseModel):
    id: int
    menu_item_id: int
    name: str
    is_vegetarian: bool
    quantity: int
    unit_price: MoneyOut
    line_total: MoneyOut
    special_instructions: str | None


class OrderOut(BaseModel):
    id: int
    session_id: int
    table_number: int
    source: OrderSource
    status: OrderStatus
    special_instructions: str | None
    status_reason: str | None
    items: list[OrderLineOut]
    subtotal: MoneyOut  # before service charge / VAT, which the bill adds
    created_at: datetime
    updated_at: datetime


class StaffOrderCreate(OrderCreate):
    """A waiter ordering on a customer's behalf. Opens the table's visit if none is open."""
    table_id: int


class OrderItemsIn(BaseModel):
    items: list[OrderLineIn] = Field(min_length=1, max_length=30)


class ReasonIn(BaseModel):
    reason: str = Field(min_length=1, max_length=300)
