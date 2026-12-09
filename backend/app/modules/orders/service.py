"""Order state machine: the single place that decides which status change is allowed, by whom.
Every change is written to order_status_history in the caller's transaction."""

from decimal import Decimal

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.modules.billing.models import Bill
from app.modules.inventory import ledger
from app.modules.menu.models import MenuCategory, MenuItem
from app.modules.orders.models import Order, OrderItem, OrderSource, OrderStatus, OrderStatusHistory
from app.modules.orders.schemas import OrderLineIn, OrderLineOut, OrderOut
from app.modules.realtime.hub import hub, session_channel, staff_channel
from app.modules.tables.models import DiningSession, RestaurantTable
from app.modules.users.models import RoleName

S, R = OrderStatus, RoleName

# (from, to) -> roles allowed to make that change. Mirrors docs/PLAN.md section 4.
TRANSITIONS: dict[tuple[OrderStatus, OrderStatus], set[RoleName]] = {
    (S.PENDING, S.ACCEPTED): {R.WAITER, R.ADMIN},
    (S.PENDING, S.REJECTED): {R.WAITER, R.ADMIN},
    (S.PENDING, S.CANCELLED): {R.CUSTOMER, R.WAITER, R.ADMIN},
    (S.ACCEPTED, S.PREPARING): {R.KITCHEN, R.ADMIN},
    (S.ACCEPTED, S.CANCELLED): {R.WAITER, R.ADMIN},
    (S.PREPARING, S.READY): {R.KITCHEN, R.ADMIN},
    (S.PREPARING, S.CANCELLED): {R.ADMIN},  # food already cooked: stock becomes waste (4.9)
    (S.READY, S.SERVED): {R.WAITER, R.KITCHEN, R.ADMIN},
    (S.READY, S.CANCELLED): {R.ADMIN},
    (S.SERVED, S.COMPLETED): {R.WAITER, R.ADMIN},  # normally done by billing
}

ACTIVE_STATUSES = {S.PENDING, S.ACCEPTED, S.PREPARING, S.READY, S.SERVED}


def record_creation(db: Session, order: Order, actor_id: int | None) -> None:
    db.add(OrderStatusHistory(order_id=order.id, from_status=None, to_status=order.status, changed_by_id=actor_id))


def transition(
    db: Session,
    order: Order,
    to: OrderStatus,
    *,
    role: RoleName,
    actor_id: int | None,
    note: str | None = None,
) -> None:
    """Validates and applies a status change. Callers lock the order row (SELECT ... FOR UPDATE)
    first, so two staff tapping at once can't both succeed."""
    allowed = TRANSITIONS.get((order.status, to))
    if allowed is None:
        raise HTTPException(
            status.HTTP_409_CONFLICT, f"Order #{order.id} is {order.status.value} and cannot become {to.value}"
        )
    if role not in allowed:
        raise HTTPException(status.HTTP_403_FORBIDDEN, f"A {role.value} cannot mark an order as {to.value}")
    # Stock moves with the status, in the same transaction (docs/PLAN.md section 5).
    if to == S.PREPARING:
        ledger.deduct_for_order(db, order, actor_id)  # 409 if an ingredient is short
    elif to == S.CANCELLED:
        ledger.waste_cooked_order(db, order, actor_id)  # no-op unless cooking had started
    db.add(OrderStatusHistory(
        order_id=order.id, from_status=order.status, to_status=to, changed_by_id=actor_id, note=note
    ))
    order.status = to
    if note and to in (S.REJECTED, S.CANCELLED):
        order.status_reason = note


# --- creation and read models (shared by customer and waiter endpoints) -----------------

def _menu_for(db: Session, lines: list[OrderLineIn]) -> dict[int, MenuItem]:
    """The ordered dishes, keyed by id. Rejects repeated dishes and dishes no longer on the menu."""
    ids = [line.menu_item_id for line in lines]
    if len(ids) != len(set(ids)):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Each dish may appear once; use the quantity instead")
    items = {
        item.id: item
        for item, category_active in db.execute(
            select(MenuItem, MenuCategory.is_active)
            .join(MenuCategory, MenuCategory.id == MenuItem.category_id)
            .where(MenuItem.id.in_(ids))
        )
        if item.is_active and category_active
    }
    if len(items) != len(ids):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Some dishes are no longer on the menu. Please refresh.")
    return items


def create_order(
    db: Session,
    session_id: int,
    lines: list[OrderLineIn],
    *,
    note: str | None,
    source: OrderSource,
    placed_by_id: int | None,
) -> Order:
    """Prices come from the database at order time; anything a client sends about price is ignored.
    Customer orders start PENDING (a waiter must accept); waiter orders go straight to the kitchen."""
    paying = db.scalar(select(Bill.id).where(Bill.session_id == session_id, Bill.payments.any()))
    if paying:
        raise HTTPException(
            status.HTTP_409_CONFLICT, "This table's bill is being paid. Please ask a waiter to start a new order."
        )
    items = _menu_for(db, lines)
    sold_out = [items[line.menu_item_id].name for line in lines if not items[line.menu_item_id].is_available]
    if sold_out:
        raise HTTPException(status.HTTP_409_CONFLICT, f"Sold out: {', '.join(sold_out)}")
    ledger.check_can_make(db, {line.menu_item_id: line.quantity for line in lines})

    order = Order(
        session_id=session_id,
        source=source,
        status=S.PENDING if source == OrderSource.CUSTOMER else S.ACCEPTED,
        placed_by_id=placed_by_id,
        accepted_by_id=placed_by_id if source == OrderSource.WAITER else None,
        special_instructions=(note or "").strip() or None,
        items=[
            OrderItem(
                menu_item_id=line.menu_item_id,
                quantity=line.quantity,
                unit_price=items[line.menu_item_id].price,
                special_instructions=(line.special_instructions or "").strip() or None,
            )
            for line in lines
        ],
    )
    db.add(order)
    db.flush()
    record_creation(db, order, placed_by_id)
    return order


def replace_items(db: Session, order: Order, lines: list[OrderLineIn], *, actor_id: int) -> None:
    """Waiter edits an order before cooking starts. Kept dishes keep their original price; added
    dishes take today's price. A sold-out dish can stay but not be added or increased."""
    if order.status not in (S.PENDING, S.ACCEPTED):
        raise HTTPException(
            status.HTTP_409_CONFLICT, f"Order #{order.id} is {order.status.value}; it can only change before cooking"
        )
    menu = _menu_for(db, lines)
    existing = {it.menu_item_id: it for it in order.items}
    sold_out = [
        menu[line.menu_item_id].name
        for line in lines
        if not menu[line.menu_item_id].is_available
        and line.quantity > (existing[line.menu_item_id].quantity if line.menu_item_id in existing else 0)
    ]
    if sold_out:
        raise HTTPException(status.HTTP_409_CONFLICT, f"Sold out: {', '.join(sold_out)}")
    ledger.check_can_make(db, {line.menu_item_id: line.quantity for line in lines})

    def summary(pairs) -> str:
        return ", ".join(f"{q}x {name}" for name, q in pairs)

    names = dict(db.execute(select(MenuItem.id, MenuItem.name).where(MenuItem.id.in_(existing))).all())
    before = summary((names[it.menu_item_id], it.quantity) for it in order.items)
    keep = {line.menu_item_id for line in lines}
    order.items[:] = [it for it in order.items if it.menu_item_id in keep]
    for line in lines:
        note = (line.special_instructions or "").strip() or None
        if line.menu_item_id in existing:
            it = existing[line.menu_item_id]
            it.quantity, it.special_instructions = line.quantity, note
        else:
            order.items.append(OrderItem(
                menu_item_id=line.menu_item_id, quantity=line.quantity,
                unit_price=menu[line.menu_item_id].price, special_instructions=note,
            ))
    after = summary((menu[line.menu_item_id].name, line.quantity) for line in lines)
    db.add(OrderStatusHistory(
        order_id=order.id, from_status=order.status, to_status=order.status, changed_by_id=actor_id,
        note=f"Items changed: {before} -> {after}"[:1000],
    ))


def publish(out: OrderOut, *, created: bool = False) -> None:
    """Push an order change to all staff and to that table visit's customers. Call after commit."""
    hub.publish(
        {staff_channel(), session_channel(out.session_id)},
        {"type": "order.created" if created else "order.updated", "order": out.model_dump(mode="json")},
    )


def orders_out(db: Session, orders: list[Order]) -> list[OrderOut]:
    if not orders:
        return []
    item_ids = {it.menu_item_id for o in orders for it in o.items}
    menu = {m.id: m for m in db.scalars(select(MenuItem).where(MenuItem.id.in_(item_ids)))}
    tables = dict(db.execute(
        select(DiningSession.id, RestaurantTable.number)
        .join(RestaurantTable, RestaurantTable.id == DiningSession.table_id)
        .where(DiningSession.id.in_({o.session_id for o in orders}))
    ).all())

    out = []
    for o in orders:
        lines = [
            OrderLineOut(
                id=it.id,
                menu_item_id=it.menu_item_id,
                name=menu[it.menu_item_id].name,
                is_vegetarian=menu[it.menu_item_id].is_vegetarian,
                quantity=it.quantity,
                unit_price=it.unit_price,
                line_total=it.unit_price * it.quantity,
                special_instructions=it.special_instructions,
            )
            for it in sorted(o.items, key=lambda x: x.id)
        ]
        out.append(OrderOut(
            id=o.id,
            session_id=o.session_id,
            table_number=tables[o.session_id],
            source=o.source,
            status=o.status,
            special_instructions=o.special_instructions,
            status_reason=o.status_reason,
            items=lines,
            subtotal=sum((line.line_total for line in lines), Decimal(0)),
            created_at=o.created_at,
            updated_at=o.updated_at,
        ))
    return out
