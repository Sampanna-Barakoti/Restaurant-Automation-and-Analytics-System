"""Stock views and manual adjustments. Purchases come in through purchase orders; cooking and
waste take stock out through the ledger."""

from datetime import date, datetime, timedelta
from decimal import Decimal
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from pydantic import BaseModel, Field
from sqlalchemy import select

from app.core import clock
from app.core.deps import DB, AdminUser, KitchenOrAdmin
from app.core.types import QtyOut, UnitCostOut
from app.modules.inventory import ledger
from app.modules.inventory.models import (
    AdjustmentReason,
    Ingredient,
    MovementType,
    StockAdjustment,
    StockBatch,
    StockMovement,
)
from app.modules.inventory.service import latest_unit_costs, to_base, units_by_code
from app.modules.users.models import User

router = APIRouter(prefix="/inventory", tags=["inventory"])


class BatchOut(BaseModel):
    id: int
    ingredient_id: int
    ingredient_name: str
    base_unit: str
    batch_code: str | None
    received_qty: QtyOut
    remaining_qty: QtyOut
    unit_cost: UnitCostOut
    received_at: datetime
    expiry_date: date | None


class MovementOut(BaseModel):
    id: int
    ingredient_id: int
    ingredient_name: str
    base_unit: str
    batch_id: int | None
    movement_type: MovementType
    quantity: QtyOut
    unit_cost: UnitCostOut
    note: str | None
    created_by_name: str | None
    created_at: datetime


class AdjustmentIn(BaseModel):
    ingredient_id: int
    quantity: Decimal = Field(max_digits=14, decimal_places=3, description="Signed: + found, - missing")
    unit_code: str
    reason: AdjustmentReason
    note: str | None = Field(default=None, max_length=500)


class LowStockOut(BaseModel):
    id: int
    name: str
    base_unit: str
    current_stock: QtyOut
    min_stock_level: QtyOut


class AlertsOut(BaseModel):
    low_stock: list[LowStockOut]
    expiring: list[BatchOut]  # includes already-expired batches that still hold stock


def _batches_out(db, batches) -> list[BatchOut]:
    ings = {i.id: i for i in db.scalars(select(Ingredient).where(Ingredient.id.in_({b.ingredient_id for b in batches})))}
    return [
        BatchOut(id=b.id, ingredient_id=b.ingredient_id, ingredient_name=ings[b.ingredient_id].name,
                 base_unit=ings[b.ingredient_id].base_unit, batch_code=b.batch_code, received_qty=b.received_qty,
                 remaining_qty=b.remaining_qty, unit_cost=b.unit_cost, received_at=b.received_at,
                 expiry_date=b.expiry_date)
        for b in batches
    ]


@router.get("/batches", response_model=list[BatchOut])
def list_batches(db: DB, _: KitchenOrAdmin, ingredient_id: int | None = None, include_empty: bool = False):
    q = select(StockBatch).order_by(StockBatch.expiry_date.asc().nulls_last(), StockBatch.received_at)
    if ingredient_id is not None:
        q = q.where(StockBatch.ingredient_id == ingredient_id)
    if not include_empty:
        q = q.where(StockBatch.remaining_qty > 0)
    return _batches_out(db, list(db.scalars(q.limit(500))))


@router.get("/movements", response_model=list[MovementOut])
def list_movements(
    db: DB,
    _: AdminUser,
    ingredient_id: int | None = None,
    type_: Annotated[MovementType | None, Query(alias="type")] = None,
    limit: int = Query(default=200, ge=1, le=1000),
):
    """The ledger, newest first."""
    q = (select(StockMovement, Ingredient.name, Ingredient.base_unit, User.full_name)
         .join(Ingredient, Ingredient.id == StockMovement.ingredient_id)
         .outerjoin(User, User.id == StockMovement.created_by_id)
         .order_by(StockMovement.created_at.desc(), StockMovement.id.desc()).limit(limit))
    if ingredient_id is not None:
        q = q.where(StockMovement.ingredient_id == ingredient_id)
    if type_ is not None:
        q = q.where(StockMovement.movement_type == type_)
    return [
        MovementOut(id=m.id, ingredient_id=m.ingredient_id, ingredient_name=name, base_unit=unit,
                    batch_id=m.batch_id, movement_type=m.movement_type, quantity=m.quantity, unit_cost=m.unit_cost,
                    note=m.note, created_by_name=by, created_at=m.created_at)
        for m, name, unit, by in db.execute(q)
    ]


@router.post("/adjustments", response_model=LowStockOut, status_code=status.HTTP_201_CREATED)
def adjust(body: AdjustmentIn, db: DB, user: AdminUser):
    """Stock count corrections. Found stock becomes a new batch at the latest purchase price;
    missing stock is taken earliest-expiry-first."""
    if body.quantity == 0:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Quantity must not be zero")
    ing = ledger.lock_ingredients(db, [body.ingredient_id]).get(body.ingredient_id)
    if ing is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Ingredient not found")
    units = units_by_code(db)
    if body.unit_code not in units:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Unknown unit '{body.unit_code}'")
    qty = to_base(abs(body.quantity), units[body.unit_code], units[ing.base_unit])
    if qty == 0:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Quantity is too small for this unit")
    note = (body.note or "").strip() or None
    adj = StockAdjustment(ingredient_id=ing.id, quantity_delta=qty if body.quantity > 0 else -qty,
                          reason=body.reason, note=note, created_by_id=user.id)
    db.add(adj)
    db.flush()
    if body.quantity > 0:
        cost = latest_unit_costs(db, [ing.id]).get(ing.id, Decimal(0))
        ledger.receive(db, ing, qty, cost, user_id=user.id, movement_type=MovementType.ADJUSTMENT,
                       adjustment_id=adj.id, note=note)
    else:
        if ing.current_stock < qty:
            raise HTTPException(status.HTTP_409_CONFLICT,
                                f"Only {ledger.fmt_qty(ing.current_stock, ing.base_unit)} of {ing.name} is in stock")
        ledger.take(db, ing, qty, MovementType.ADJUSTMENT, user_id=user.id, adjustment_id=adj.id, note=note)
        ledger.announce_low([ing])
    db.commit()
    return LowStockOut.model_validate(ing, from_attributes=True)


@router.get("/alerts", response_model=AlertsOut)
def alerts(db: DB, _: KitchenOrAdmin, expiring_within_days: int = Query(default=3, ge=0, le=60)):
    low = db.scalars(select(Ingredient).where(
        Ingredient.is_active, Ingredient.min_stock_level > 0, Ingredient.current_stock <= Ingredient.min_stock_level
    ).order_by(Ingredient.name))
    expiring = db.scalars(select(StockBatch).where(
        StockBatch.remaining_qty > 0, StockBatch.expiry_date <= clock.today() + timedelta(days=expiring_within_days)
    ).order_by(StockBatch.expiry_date))
    return AlertsOut(low_stock=[LowStockOut.model_validate(i, from_attributes=True) for i in low],
                     expiring=_batches_out(db, list(expiring)))
