from datetime import datetime
from enum import StrEnum

from sqlalchemy import CheckConstraint, DateTime, ForeignKey, Index, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core.db import Base, CreatedAt, IntPK, Money, UpdatedAt, str_enum


class OrderStatus(StrEnum):
    PENDING = "pending"  # customer placed, waiting for a waiter
    ACCEPTED = "accepted"  # in the kitchen queue
    REJECTED = "rejected"
    PREPARING = "preparing"  # stock deducted on entering this state
    READY = "ready"
    SERVED = "served"
    COMPLETED = "completed"  # bill paid
    CANCELLED = "cancelled"


class OrderSource(StrEnum):
    CUSTOMER = "customer"
    WAITER = "waiter"


class Order(Base):
    """The order id doubles as the human-facing order number."""

    __tablename__ = "orders"
    __table_args__ = (Index("ix_orders_status_created", "status", "created_at"),)

    id: Mapped[IntPK]
    session_id: Mapped[int] = mapped_column(ForeignKey("dining_sessions.id"), index=True)
    source: Mapped[OrderSource] = mapped_column(str_enum(OrderSource))
    status: Mapped[OrderStatus] = mapped_column(str_enum(OrderStatus))
    placed_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"))  # null when customer placed
    accepted_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"))
    special_instructions: Mapped[str | None] = mapped_column(Text)
    status_reason: Mapped[str | None] = mapped_column(Text)  # rejection / cancellation reason
    # Idempotency guard for stock deduction: set in the same transaction as the ledger rows.
    stock_deducted_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[CreatedAt]
    updated_at: Mapped[UpdatedAt]

    items: Mapped[list["OrderItem"]] = relationship(cascade="all, delete-orphan")


class OrderItem(Base):
    __tablename__ = "order_items"
    __table_args__ = (
        CheckConstraint("quantity > 0", name="quantity_positive"),
        CheckConstraint("unit_price >= 0", name="price_non_negative"),
    )

    id: Mapped[IntPK]
    order_id: Mapped[int] = mapped_column(ForeignKey("orders.id", ondelete="CASCADE"), index=True)
    menu_item_id: Mapped[int] = mapped_column(ForeignKey("menu_items.id"), index=True)
    quantity: Mapped[int]
    unit_price: Mapped[Money]  # price snapshot at order time
    special_instructions: Mapped[str | None] = mapped_column(Text)


class OrderStatusHistory(Base):
    __tablename__ = "order_status_history"

    id: Mapped[IntPK]
    order_id: Mapped[int] = mapped_column(ForeignKey("orders.id", ondelete="CASCADE"), index=True)
    from_status: Mapped[OrderStatus | None] = mapped_column(str_enum(OrderStatus, "from_status"))
    to_status: Mapped[OrderStatus] = mapped_column(str_enum(OrderStatus, "to_status"))
    changed_by_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"))  # null = customer
    note: Mapped[str | None] = mapped_column(Text)
    changed_at: Mapped[CreatedAt]
