"""The stock ledger: the only code that changes stock (docs/PLAN.md section 5).

Every change writes stock_movements rows and updates ingredients.current_stock (a cached total)
in the caller's transaction, so SUM(movements) == current_stock always holds.
Locks: ingredients first (by id), then their batches, so concurrent cooks can't oversell or deadlock.
"""

from collections import defaultdict
from datetime import UTC, date, datetime
from decimal import ROUND_HALF_UP, Decimal

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.modules.inventory.models import Ingredient, MovementType, StockBatch, StockMovement
from app.modules.inventory.service import to_base, units_by_code
from app.modules.menu.models import MenuItem, RecipeIngredient
from app.modules.orders.models import Order
from app.modules.realtime.hub import hub, staff_channel
from app.modules.waste.models import WasteReason, WasteRecord, WasteType

M = MovementType


def fmt_qty(q: Decimal, unit: str) -> str:
    return f"{q.normalize():f} {unit}"


def lock_ingredients(db: Session, ids) -> dict[int, Ingredient]:
    return {
        i.id: i
        for i in db.scalars(select(Ingredient).where(Ingredient.id.in_(sorted(set(ids)))).order_by(Ingredient.id)
                            .with_for_update())
    }


# --- what dishes need ------------------------------------------------------------

def needs_for(db: Session, dish_quantities: dict[int, int]) -> dict[int, dict[int, Decimal]]:
    """{menu_item_id: {ingredient_id: base-unit quantity for the given portions}}. Dishes without a
    recipe need nothing (e.g. bottled drinks not tracked as stock)."""
    if not dish_quantities:
        return {}
    units = units_by_code(db)
    rows = db.execute(
        select(RecipeIngredient, Ingredient.base_unit)
        .join(Ingredient, Ingredient.id == RecipeIngredient.ingredient_id)
        .where(RecipeIngredient.menu_item_id.in_(dish_quantities))
    ).all()
    out: dict[int, dict[int, Decimal]] = defaultdict(dict)
    for r, base in rows:
        per_portion = to_base(r.quantity, units[r.unit_code], units[base])
        out[r.menu_item_id][r.ingredient_id] = per_portion * dish_quantities[r.menu_item_id]
    return out


def shortages(db: Session, needs: dict[int, Decimal], ingredients: dict[int, Ingredient] | None = None) -> list[str]:
    """Human-readable shortfalls, e.g. 'Chicken (need 500 g, have 200 g)'."""
    ingredients = ingredients or {i.id: i for i in db.scalars(select(Ingredient).where(Ingredient.id.in_(needs)))}
    return [
        f"{ingredients[i].name} (need {fmt_qty(q, ingredients[i].base_unit)}, "
        f"have {fmt_qty(ingredients[i].current_stock, ingredients[i].base_unit)})"
        for i, q in sorted(needs.items())
        if ingredients[i].current_stock < q
    ]


def check_can_make(db: Session, dish_quantities: dict[int, int]) -> None:
    """Ordering-time check (no locks, nothing reserved): refuse dishes we clearly can't cook.
    The binding check is at Start cooking."""
    per_dish = needs_for(db, dish_quantities)
    total: dict[int, Decimal] = defaultdict(Decimal)
    for needs in per_dish.values():
        for ing, q in needs.items():
            total[ing] += q
    if not total:
        return
    ingredients = {i.id: i for i in db.scalars(select(Ingredient).where(Ingredient.id.in_(total)))}
    short = {i for i, q in total.items() if ingredients[i].current_stock < q}
    if short:
        dishes = sorted(db.scalars(select(MenuItem.name).where(
            MenuItem.id.in_([d for d, n in per_dish.items() if short & n.keys()]))))
        raise HTTPException(status.HTTP_409_CONFLICT, f"Not enough stock for: {', '.join(dishes)}")


# --- moving stock ------------------------------------------------------------------

def receive(db: Session, ing: Ingredient, qty: Decimal, unit_cost: Decimal, *, user_id: int | None,
            expiry: date | None = None, batch_code: str | None = None, po_item_id: int | None = None,
            movement_type: MovementType = M.PURCHASE, adjustment_id: int | None = None,
            note: str | None = None) -> StockBatch:
    """Adds stock as a new batch (base-unit quantity and cost)."""
    batch = StockBatch(ingredient_id=ing.id, purchase_order_item_id=po_item_id, batch_code=batch_code,
                       received_qty=qty, remaining_qty=qty, unit_cost=unit_cost, expiry_date=expiry)
    db.add(batch)
    db.flush()
    db.add(StockMovement(ingredient_id=ing.id, batch_id=batch.id, movement_type=movement_type, quantity=qty,
                         unit_cost=unit_cost, purchase_order_item_id=po_item_id, adjustment_id=adjustment_id,
                         note=note, created_by_id=user_id))
    ing.current_stock += qty
    return batch


def take(db: Session, ing: Ingredient, qty: Decimal, movement_type: MovementType, *, user_id: int | None,
         order_item_id: int | None = None, waste_record_id: int | None = None, adjustment_id: int | None = None,
         batch_id: int | None = None, note: str | None = None) -> Decimal:
    """Removes stock FEFO (earliest expiry first; undated batches last), or from one batch.
    Caller has locked `ing` and checked there is enough. Returns the cost of what was taken."""
    q = (select(StockBatch).where(StockBatch.ingredient_id == ing.id, StockBatch.remaining_qty > 0)
         .order_by(StockBatch.expiry_date.asc().nulls_last(), StockBatch.received_at, StockBatch.id)
         .with_for_update())
    if batch_id is not None:
        q = q.where(StockBatch.id == batch_id)
    left, cost = qty, Decimal(0)
    for batch in db.scalars(q):
        used = min(left, batch.remaining_qty)
        batch.remaining_qty -= used
        db.add(StockMovement(ingredient_id=ing.id, batch_id=batch.id, movement_type=movement_type, quantity=-used,
                             unit_cost=batch.unit_cost, order_item_id=order_item_id,
                             waste_record_id=waste_record_id, adjustment_id=adjustment_id, note=note,
                             created_by_id=user_id))
        cost += used * batch.unit_cost
        left -= used
        if left == 0:
            break
    if left > 0:  # only if the cached total and batches disagree, or the one batch is too small
        raise HTTPException(status.HTTP_409_CONFLICT,
                            f"Not enough {ing.name} in stock (short by {fmt_qty(left, ing.base_unit)})")
    ing.current_stock -= qty
    return cost.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def announce_low(ingredients) -> None:
    low = [i for i in ingredients if i.min_stock_level > 0 and i.current_stock <= i.min_stock_level]
    if low:
        hub.publish({staff_channel()}, {"type": "stock.low", "ingredients": [
            {"id": i.id, "name": i.name, "current_stock": str(i.current_stock), "base_unit": i.base_unit}
            for i in low]})


# --- order lifecycle hooks ------------------------------------------------------------

def deduct_for_order(db: Session, order: Order, user_id: int | None) -> None:
    """Order -> PREPARING. Idempotent: a repeated call (double tap) does nothing."""
    if order.stock_deducted_at is not None:
        return
    per_dish = needs_for(db, {it.menu_item_id: it.quantity for it in order.items})
    total: dict[int, Decimal] = defaultdict(Decimal)
    for needs in per_dish.values():
        for ing, q in needs.items():
            total[ing] += q
    ingredients = lock_ingredients(db, total)
    short = shortages(db, total, ingredients)
    if short:
        raise HTTPException(status.HTTP_409_CONFLICT, "Not enough stock to cook this order: " + "; ".join(short))
    for item in order.items:
        for ing_id, q in per_dish.get(item.menu_item_id, {}).items():
            take(db, ingredients[ing_id], q, M.CONSUMPTION, user_id=user_id, order_item_id=item.id,
                 note=f"Order #{order.id}")
    order.stock_deducted_at = datetime.now(UTC)
    announce_low(ingredients.values())


def waste_cooked_order(db: Session, order: Order, user_id: int | None) -> None:
    """Cancelled after cooking began: stock is not restored. Each consumption is reversed and
    re-booked as waste, so reports show it as waste rather than as food sold."""
    if order.stock_deducted_at is None:
        return
    for item in order.items:
        consumed = list(db.scalars(select(StockMovement).where(
            StockMovement.order_item_id == item.id, StockMovement.movement_type == M.CONSUMPTION)))
        record = WasteRecord(waste_type=WasteType.FOOD, menu_item_id=item.menu_item_id, order_item_id=item.id,
                             quantity=Decimal(item.quantity), reason=WasteReason.CANCELLED_AFTER_PREP,
                             note=f"Order #{order.id} cancelled after cooking started", recorded_by_id=user_id,
                             cost=sum((-m.quantity * m.unit_cost for m in consumed), Decimal(0))
                             .quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
        db.add(record)
        db.flush()
        for m in consumed:
            for kind, sign in ((M.REVERSAL, 1), (M.WASTE, -1)):
                db.add(StockMovement(ingredient_id=m.ingredient_id, batch_id=m.batch_id, movement_type=kind,
                                     quantity=sign * -m.quantity, unit_cost=m.unit_cost, order_item_id=item.id,
                                     waste_record_id=record.id if kind == M.WASTE else None,
                                     note=f"Order #{order.id} cancelled", created_by_id=user_id))

