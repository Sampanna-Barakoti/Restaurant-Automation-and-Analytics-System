from decimal import Decimal

from sqlalchemy import CheckConstraint, ForeignKey, String, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core.db import Base, CreatedAt, IntPK, Money, Qty, UpdatedAt


class MenuCategory(Base):
    __tablename__ = "menu_categories"

    id: Mapped[IntPK]
    name: Mapped[str] = mapped_column(String(80), unique=True)
    description: Mapped[str | None] = mapped_column(Text)
    display_order: Mapped[int] = mapped_column(default=0)
    is_active: Mapped[bool] = mapped_column(default=True)


class MenuItem(Base):
    __tablename__ = "menu_items"
    __table_args__ = (CheckConstraint("price >= 0", name="price_non_negative"),)

    id: Mapped[IntPK]
    category_id: Mapped[int] = mapped_column(ForeignKey("menu_categories.id"), index=True)
    name: Mapped[str] = mapped_column(String(120), unique=True)
    description: Mapped[str | None] = mapped_column(Text)
    price: Mapped[Money]
    is_vegetarian: Mapped[bool]
    is_available: Mapped[bool] = mapped_column(default=True)  # manual toggle by admin/kitchen
    is_active: Mapped[bool] = mapped_column(default=True)  # soft delete
    image_path: Mapped[str | None] = mapped_column(String(255))
    prep_time_minutes: Mapped[int | None]
    created_at: Mapped[CreatedAt]
    updated_at: Mapped[UpdatedAt]

    recipe: Mapped[list["RecipeIngredient"]] = relationship(cascade="all, delete-orphan")

    @property
    def image_url(self) -> str | None:
        return f"/media/{self.image_path}" if self.image_path else None


class RecipeIngredient(Base):
    """A menu item's recipe is the set of its rows here (no separate 1:1 recipes table)."""

    __tablename__ = "recipe_ingredients"
    __table_args__ = (CheckConstraint("quantity > 0", name="quantity_positive"),)

    menu_item_id: Mapped[int] = mapped_column(ForeignKey("menu_items.id", ondelete="CASCADE"), primary_key=True)
    ingredient_id: Mapped[int] = mapped_column(ForeignKey("ingredients.id"), primary_key=True, index=True)
    quantity: Mapped[Qty]
    unit_code: Mapped[str] = mapped_column(ForeignKey("units.code"))
