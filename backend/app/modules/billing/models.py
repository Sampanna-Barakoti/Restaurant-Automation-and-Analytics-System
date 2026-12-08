from decimal import Decimal
from enum import StrEnum

from sqlalchemy import CheckConstraint, ForeignKey, Index, Numeric, String, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core.db import Base, CreatedAt, IntPK, Money, UpdatedAt, str_enum


class BillStatus(StrEnum):
    UNPAID = "unpaid"
    PARTIALLY_PAID = "partially_paid"
    PAID = "paid"
    REFUNDED = "refunded"
    VOID = "void"


class PaymentKind(StrEnum):
    PAYMENT = "payment"
    REFUND = "refund"


class PaymentMethod(StrEnum):
    CASH = "cash"
    CARD = "card"
    WALLET = "wallet"  # eSewa / Khalti etc. — recorded only, not processed


class RestaurantSettings(Base):
    """Single-row table (id = 1), editable by admin."""

    __tablename__ = "restaurant_settings"
    __table_args__ = (
        CheckConstraint("id = 1", name="single_row"),
        CheckConstraint("vat_rate >= 0 AND vat_rate <= 100", name="vat_range"),
        CheckConstraint("service_charge_rate >= 0 AND service_charge_rate <= 100", name="service_range"),
    )

    id: Mapped[IntPK]
    name: Mapped[str] = mapped_column(String(120))
    currency: Mapped[str] = mapped_column(String(3))
    vat_rate: Mapped[Decimal] = mapped_column(Numeric(5, 2))  # percent
    service_charge_rate: Mapped[Decimal] = mapped_column(Numeric(5, 2))  # percent
    updated_at: Mapped[UpdatedAt]


class Bill(Base):
    __tablename__ = "bills"
    __table_args__ = (
        CheckConstraint(
            "subtotal >= 0 AND discount_amount >= 0 AND discount_amount <= subtotal"
            " AND service_charge >= 0 AND tax_amount >= 0 AND total >= 0",
            name="amounts_valid",
        ),
        Index("ix_bills_generated_at", "generated_at"),
    )

    id: Mapped[IntPK]
    session_id: Mapped[int] = mapped_column(ForeignKey("dining_sessions.id"), unique=True)
    subtotal: Mapped[Money]
    discount_amount: Mapped[Money] = mapped_column(default=Decimal(0))
    discount_reason: Mapped[str | None] = mapped_column(Text)
    discount_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"))
    # Rates are copied from settings at generation time so later rate changes don't alter old bills.
    service_charge_rate: Mapped[Decimal] = mapped_column(Numeric(5, 2))
    service_charge: Mapped[Money]
    vat_rate: Mapped[Decimal] = mapped_column(Numeric(5, 2))
    tax_amount: Mapped[Money]
    total: Mapped[Money]
    status: Mapped[BillStatus] = mapped_column(str_enum(BillStatus), default=BillStatus.UNPAID)
    generated_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"))
    generated_at: Mapped[CreatedAt]
    updated_at: Mapped[UpdatedAt]

    payments: Mapped[list["Payment"]] = relationship()


class Payment(Base):
    __tablename__ = "payments"
    __table_args__ = (CheckConstraint("amount > 0", name="amount_positive"),)

    id: Mapped[IntPK]
    bill_id: Mapped[int] = mapped_column(ForeignKey("bills.id"), index=True)
    kind: Mapped[PaymentKind] = mapped_column(str_enum(PaymentKind))
    method: Mapped[PaymentMethod] = mapped_column(str_enum(PaymentMethod))
    amount: Mapped[Money]  # always positive; `kind` gives the direction
    reference: Mapped[str | None] = mapped_column(String(120))
    received_by_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[CreatedAt]
