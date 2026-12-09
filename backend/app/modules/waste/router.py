"""Waste recording and reports. Recording takes the stock out through the ledger (WASTE movements)."""

from datetime import date, datetime, time, timedelta
from decimal import Decimal
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import case, func, literal, select
from sqlalchemy.orm import Session

from app.core.deps import DB, KitchenOrAdmin
from app.modules.inventory import ledger
from app.modules.inventory.models import Ingredient, MovementType, StockBatch
from app.modules.inventory.service import to_base, units_by_code
from app.modules.menu.models import MenuItem
from app.modules.users.models import User
from app.modules.waste.models import WasteReason, WasteRecord, WasteType
from app.modules.waste.schemas import ItemTotal, ReasonTotal, WasteIn, WasteOut, WasteSummary

router = APIRouter(prefix="/waste", tags=["waste"])
CENT = Decimal("0.01")


def _range(from_: date | None, to: date | None) -> tuple[datetime, datetime]:
    """Inclusive local dates -> [start, end). Default: today."""
    start = from_ or date.today()
    end = (to or from_ or date.today()) + timedelta(days=1)
    return datetime.combine(start, time.min).astimezone(), datetime.combine(end, time.min).astimezone()


def _out(db: Session, records: list[WasteRecord]) -> list[WasteOut]:
    ing = dict(db.execute(select(Ingredient.id, Ingredient.name).where(
        Ingredient.id.in_({r.ingredient_id for r in records if r.ingredient_id}))).all())
    dish = dict(db.execute(select(MenuItem.id, MenuItem.name).where(
        MenuItem.id.in_({r.menu_item_id for r in records if r.menu_item_id}))).all())
    who = dict(db.execute(select(User.id, User.full_name).where(
        User.id.in_({r.recorded_by_id for r in records if r.recorded_by_id}))).all())
    return [
        WasteOut(
            id=r.id, waste_type=r.waste_type,
            item_id=r.ingredient_id or r.menu_item_id,
            item_name=ing[r.ingredient_id] if r.ingredient_id else dish[r.menu_item_id],
            quantity=r.quantity, unit=r.unit_code or "portions", reason=r.reason, cost=r.cost, note=r.note,
            order_item_id=r.order_item_id, recorded_by_name=who.get(r.recorded_by_id), recorded_at=r.recorded_at,
        )
        for r in records
    ]


@router.post("", response_model=WasteOut, status_code=status.HTTP_201_CREATED)
def record_waste(body: WasteIn, db: DB, user: KitchenOrAdmin):
    note = (body.note or "").strip() or None
    if body.waste_type == WasteType.INGREDIENT:
        ings = ledger.lock_ingredients(db, [body.ingredient_id])
        ing = ings.get(body.ingredient_id)
        if ing is None:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Ingredient not found")
        units = units_by_code(db)
        if body.unit_code not in units:
            raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Unknown unit '{body.unit_code}'")
        qty = to_base(body.quantity, units[body.unit_code], units[ing.base_unit])
        if body.batch_id is not None:
            batch = db.get(StockBatch, body.batch_id)
            if batch is None or batch.ingredient_id != ing.id:
                raise HTTPException(status.HTTP_400_BAD_REQUEST, "That batch is not this ingredient's")
            if batch.remaining_qty < qty:
                raise HTTPException(status.HTTP_409_CONFLICT, f"That batch only holds "
                                    f"{ledger.fmt_qty(batch.remaining_qty, ing.base_unit)}")
        elif ing.current_stock < qty:
            raise HTTPException(status.HTTP_409_CONFLICT,
                                f"Only {ledger.fmt_qty(ing.current_stock, ing.base_unit)} of {ing.name} is in stock")
        record = WasteRecord(waste_type=WasteType.INGREDIENT, ingredient_id=ing.id, batch_id=body.batch_id,
                             quantity=body.quantity, unit_code=body.unit_code, reason=body.reason, note=note,
                             recorded_by_id=user.id)
        db.add(record)
        db.flush()
        record.cost = ledger.take(db, ing, qty, MovementType.WASTE, user_id=user.id, waste_record_id=record.id,
                                  batch_id=body.batch_id, note=f"Waste: {body.reason.value}")
    else:
        dish = db.get(MenuItem, body.menu_item_id)
        if dish is None:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Dish not found")
        portions = int(body.quantity)
        needs = ledger.needs_for(db, {dish.id: portions}).get(dish.id, {})
        ings = ledger.lock_ingredients(db, needs)
        short = ledger.shortages(db, needs, ings)
        if short:
            raise HTTPException(status.HTTP_409_CONFLICT,
                                "Stock doesn't cover this dish's recipe: " + "; ".join(short) +
                                ". Record the ingredients actually wasted, or adjust stock first.")
        record = WasteRecord(waste_type=WasteType.FOOD, menu_item_id=dish.id, quantity=body.quantity,
                             reason=body.reason, note=note, recorded_by_id=user.id)
        db.add(record)
        db.flush()
        record.cost = sum((ledger.take(db, ings[i], q, MovementType.WASTE, user_id=user.id,
                                       waste_record_id=record.id, note=f"Waste: {dish.name} ({body.reason.value})")
                           for i, q in needs.items()), Decimal(0))  # no recipe: counted, cost 0
    ledger.announce_low(ings.values())
    db.commit()
    return _out(db, [record])[0]


@router.get("", response_model=list[WasteOut])
def list_waste(
    db: DB,
    _: KitchenOrAdmin,
    from_: Annotated[date | None, Query(alias="from")] = None,
    to: date | None = None,
    type_: Annotated[WasteType | None, Query(alias="type")] = None,
    reason: WasteReason | None = None,
):
    start, end = _range(from_, to)
    q = select(WasteRecord).where(WasteRecord.recorded_at >= start, WasteRecord.recorded_at < end)
    if type_:
        q = q.where(WasteRecord.waste_type == type_)
    if reason:
        q = q.where(WasteRecord.reason == reason)
    return _out(db, list(db.scalars(q.order_by(WasteRecord.recorded_at.desc()).limit(1000))))


@router.get("/summary", response_model=WasteSummary)
def waste_summary(
    db: DB, _: KitchenOrAdmin, from_: Annotated[date | None, Query(alias="from")] = None, to: date | None = None
):
    start, end = _range(from_, to)
    in_range = (WasteRecord.recorded_at >= start, WasteRecord.recorded_at < end)
    zero = literal(Decimal(0))
    totals = db.execute(select(
        func.count(),
        func.coalesce(func.sum(WasteRecord.cost), zero),
        func.coalesce(func.sum(case((WasteRecord.waste_type == WasteType.FOOD, WasteRecord.cost), else_=zero)), zero),
    ).where(*in_range)).one()
    by_reason = db.execute(
        select(WasteRecord.reason, func.count(), func.sum(WasteRecord.cost)).where(*in_range)
        .group_by(WasteRecord.reason).order_by(func.sum(WasteRecord.cost).desc())
    ).all()
    name = func.coalesce(Ingredient.name, MenuItem.name)
    top = db.execute(
        select(WasteRecord.waste_type, name, func.count(), func.sum(WasteRecord.cost))
        .outerjoin(Ingredient, Ingredient.id == WasteRecord.ingredient_id)
        .outerjoin(MenuItem, MenuItem.id == WasteRecord.menu_item_id)
        .where(*in_range).group_by(WasteRecord.waste_type, name)
        .order_by(func.sum(WasteRecord.cost).desc(), name).limit(10)
    ).all()
    count, total, food = totals
    return WasteSummary(
        total_cost=total, records=count, food_cost=food, ingredient_cost=total - food,
        by_reason=[ReasonTotal(reason=r, records=n, cost=c) for r, n, c in by_reason],
        top_items=[ItemTotal(waste_type=t, item_name=nm, records=n, cost=c) for t, nm, n, c in top],
    )

