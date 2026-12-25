from datetime import date

from sqlalchemy import CheckConstraint, Date, String, Text
from sqlalchemy.orm import Mapped, mapped_column

from app.core.db import Base, CreatedAt, IntPK


class Offer(Base):
    """A promotion shown to customers. It is information only: it never changes a price or a bill."""

    __tablename__ = "offers"
    __table_args__ = (CheckConstraint("ends_on IS NULL OR starts_on IS NULL OR ends_on >= starts_on", name="dates_in_order"),)

    id: Mapped[IntPK]
    title: Mapped[str] = mapped_column(String(80))
    description: Mapped[str | None] = mapped_column(Text)
    badge: Mapped[str | None] = mapped_column(String(24))  # short free text, e.g. "Happy hour"
    image_path: Mapped[str | None] = mapped_column(String(255))
    starts_on: Mapped[date | None] = mapped_column(Date)
    ends_on: Mapped[date | None] = mapped_column(Date)
    display_order: Mapped[int] = mapped_column(default=0)
    is_active: Mapped[bool] = mapped_column(default=True)
    created_at: Mapped[CreatedAt]

    @property
    def image_url(self) -> str | None:
        return f"/media/{self.image_path}" if self.image_path else None

    def is_current(self, on: date) -> bool:
        return self.is_active and (self.starts_on is None or self.starts_on <= on) and (
            self.ends_on is None or self.ends_on >= on)
