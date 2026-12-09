"""Unit conversion and ingredient costing shared by recipes, stock deduction and analytics."""

from decimal import ROUND_HALF_UP, Decimal

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import distinct_on
from sqlalchemy.orm import Session

from app.modules.inventory.models import Ingredient, StockBatch, Unit

QTY_STEP = Decimal("0.001")  # matches NUMERIC(14,3)


def units_by_code(db: Session) -> dict[str, Unit]:
    return {u.code: u for u in db.scalars(select(Unit))}


def to_base(quantity: Decimal, unit: Unit, base_unit: Unit) -> Decimal:
    """Convert a quantity into the ingredient's base unit (e.g. 0.25 kg -> 250 g).
    Refuses to mix dimensions: grams can't become pieces."""
    if unit.dimension != base_unit.dimension:
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST,
            f"Unit '{unit.code}' measures {unit.dimension}, but this ingredient is measured in "
            f"'{base_unit.code}' ({base_unit.dimension})",
        )
    factor = unit.factor_to_base / base_unit.factor_to_base
    return (quantity * factor).quantize(QTY_STEP, rounding=ROUND_HALF_UP)


def latest_unit_costs(db: Session, ingredient_ids: list[int] | None = None) -> dict[int, Decimal]:
    """Most recent purchase price per base unit, per ingredient. Used for *estimates* (recipe cost);
    actual consumption cost comes from the batches consumed (FEFO) in the stock ledger."""
    q = (
        select(StockBatch.ingredient_id, StockBatch.unit_cost)
        .ext(distinct_on(StockBatch.ingredient_id))
        .order_by(StockBatch.ingredient_id, StockBatch.received_at.desc(), StockBatch.id.desc())
    )
    if ingredient_ids is not None:
        q = q.where(StockBatch.ingredient_id.in_(ingredient_ids))
    return {ing_id: cost for ing_id, cost in db.execute(q)}


def is_low_stock(ingredient: Ingredient) -> bool:
    return ingredient.min_stock_level > 0 and ingredient.current_stock <= ingredient.min_stock_level
