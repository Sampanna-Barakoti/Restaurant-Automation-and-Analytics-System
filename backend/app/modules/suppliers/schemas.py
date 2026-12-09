from datetime import date, datetime
from decimal import Decimal

from pydantic import BaseModel, Field

from app.core.types import MoneyOut, QtyOut, UnitCostOut
from app.modules.suppliers.models import PurchaseOrderStatus


class SupplierIn(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    contact_person: str | None = Field(default=None, max_length=120)
    phone: str | None = Field(default=None, max_length=30)
    email: str | None = Field(default=None, max_length=255)
    address: str | None = Field(default=None, max_length=500)


class SupplierUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    contact_person: str | None = Field(default=None, max_length=120)
    phone: str | None = Field(default=None, max_length=30)
    email: str | None = Field(default=None, max_length=255)
    address: str | None = Field(default=None, max_length=500)
    is_active: bool | None = None


class SupplierOut(SupplierIn):
    id: int
    is_active: bool


class PurchaseItemIn(BaseModel):
    ingredient_id: int
    quantity: Decimal = Field(gt=0, max_digits=14, decimal_places=3)
    unit_code: str
    unit_cost: Decimal = Field(ge=0, max_digits=14, decimal_places=4, description="Price per unit_code")
    expiry_date: date | None = None


class PurchaseCreate(BaseModel):
    supplier_id: int
    notes: str | None = Field(default=None, max_length=1000)
    items: list[PurchaseItemIn] = Field(min_length=1, max_length=100)


class PurchaseUpdate(BaseModel):
    """Only while draft/ordered. status may move draft -> ordered, or to cancelled."""
    status: PurchaseOrderStatus | None = None
    notes: str | None = Field(default=None, max_length=1000)
    items: list[PurchaseItemIn] | None = Field(default=None, min_length=1, max_length=100)


class PurchaseItemOut(BaseModel):
    id: int
    ingredient_id: int
    ingredient_name: str
    quantity: QtyOut
    unit_code: str
    unit_cost: UnitCostOut
    line_total: MoneyOut
    expiry_date: date | None


class PurchaseOut(BaseModel):
    id: int
    supplier_id: int
    supplier_name: str
    status: PurchaseOrderStatus
    order_date: date
    received_at: datetime | None
    notes: str | None
    items: list[PurchaseItemOut]
    total: MoneyOut
