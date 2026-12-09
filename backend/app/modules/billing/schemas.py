from datetime import datetime
from decimal import Decimal

from pydantic import BaseModel, Field, model_validator

from app.core.types import MoneyOut
from app.modules.billing.models import BillStatus, PaymentKind, PaymentMethod

RateOut = MoneyOut  # percentages print with 2 decimals too ("13.00")


class SettingsOut(BaseModel):
    name: str
    currency: str
    vat_rate: RateOut
    service_charge_rate: RateOut


class SettingsUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    vat_rate: Decimal | None = Field(default=None, ge=0, le=100, decimal_places=2)
    service_charge_rate: Decimal | None = Field(default=None, ge=0, le=100, decimal_places=2)


class DiscountIn(BaseModel):
    """Exactly one of amount / percent. 0 removes the discount."""
    amount: Decimal | None = Field(default=None, ge=0, decimal_places=2)
    percent: Decimal | None = Field(default=None, ge=0, le=100, decimal_places=2)
    reason: str = Field(min_length=1, max_length=300)

    @model_validator(mode="after")
    def _one_of(self):
        if (self.amount is None) == (self.percent is None):
            raise ValueError("Give either amount or percent")
        return self


class PaymentIn(BaseModel):
    method: PaymentMethod
    amount: Decimal = Field(gt=0, decimal_places=2)
    reference: str | None = Field(default=None, max_length=120)


class RefundIn(BaseModel):
    method: PaymentMethod
    amount: Decimal = Field(gt=0, decimal_places=2)
    reason: str = Field(min_length=1, max_length=120)


class BillLineOut(BaseModel):
    menu_item_id: int
    name: str
    quantity: int
    unit_price: MoneyOut
    line_total: MoneyOut


class PaymentOut(BaseModel):
    id: int
    kind: PaymentKind
    method: PaymentMethod
    amount: MoneyOut
    reference: str | None
    received_by_name: str
    created_at: datetime


class BillOut(BaseModel):
    id: int
    session_id: int
    table_number: int
    status: BillStatus
    lines: list[BillLineOut]
    subtotal: MoneyOut
    discount_amount: MoneyOut
    discount_reason: str | None
    service_charge_rate: RateOut
    service_charge: MoneyOut
    vat_rate: RateOut
    tax_amount: MoneyOut
    total: MoneyOut
    paid: MoneyOut  # payments minus refunds
    due: MoneyOut
    payments: list[PaymentOut]
    generated_at: datetime
