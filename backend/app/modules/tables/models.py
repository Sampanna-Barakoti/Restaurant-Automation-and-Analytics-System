from datetime import datetime
from enum import StrEnum

from sqlalchemy import CheckConstraint, DateTime, ForeignKey, Index, String, text
from sqlalchemy.orm import Mapped, mapped_column

from app.core.db import Base, CreatedAt, IntPK, str_enum


class TableStatus(StrEnum):
    AVAILABLE = "available"
    OCCUPIED = "occupied"
    RESERVED = "reserved"
    CLEANING = "cleaning"
    OUT_OF_SERVICE = "out_of_service"


class SessionStatus(StrEnum):
    OPEN = "open"
    CLOSED = "closed"


class RestaurantTable(Base):
    __tablename__ = "restaurant_tables"
    __table_args__ = (CheckConstraint("capacity > 0", name="capacity_positive"),)

    id: Mapped[IntPK]
    number: Mapped[int] = mapped_column(unique=True)
    capacity: Mapped[int] = mapped_column(default=4)
    status: Mapped[TableStatus] = mapped_column(str_enum(TableStatus), default=TableStatus.AVAILABLE)
    # Random, unguessable token printed in the QR; regenerating it invalidates old printed codes.
    qr_token: Mapped[str] = mapped_column(String(64), unique=True)
    assigned_waiter_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"))
    is_active: Mapped[bool] = mapped_column(default=True)
    created_at: Mapped[CreatedAt]


class DiningSession(Base):
    """One table visit. Groups all orders of that visit; billed once."""

    __tablename__ = "dining_sessions"
    __table_args__ = (
        Index(
            "uq_dining_sessions_one_open_per_table",
            "table_id",
            unique=True,
            postgresql_where=text("status = 'open'"),
        ),
    )

    id: Mapped[IntPK]
    table_id: Mapped[int] = mapped_column(ForeignKey("restaurant_tables.id"), index=True)
    status: Mapped[SessionStatus] = mapped_column(str_enum(SessionStatus), default=SessionStatus.OPEN)
    opened_at: Mapped[CreatedAt]
    closed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
