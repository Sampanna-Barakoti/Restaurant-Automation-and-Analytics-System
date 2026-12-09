"""Staff order endpoints. Waiters see every table's orders: the workflow sends a new order to all waiters."""

from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.deps import DB, CurrentUser, StaffUser
from app.modules.orders.models import Order, OrderSource, OrderStatus
from app.modules.orders.schemas import OrderItemsIn, OrderOut, ReasonIn, StaffOrderCreate
from app.modules.orders.service import ACTIVE_STATUSES, create_order, orders_out, publish, replace_items, transition
from app.modules.tables.models import DiningSession, RestaurantTable
from app.modules.tables.router import get_or_open_session
from app.modules.users.models import RoleName, User

router = APIRouter(prefix="/orders", tags=["orders"])


def _locked(db: Session, order_id: int) -> Order:
    order = db.scalars(select(Order).where(Order.id == order_id).with_for_update()).first()
    if order is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Order not found")
    return order


def _move(db: Session, order_id: int, to: OrderStatus, user: User, note: str | None = None) -> OrderOut:
    order = _locked(db, order_id)
    transition(db, order, to, role=RoleName(user.role_name), actor_id=user.id, note=note)
    if to == OrderStatus.ACCEPTED:
        order.accepted_by_id = user.id
    db.commit()
    out = orders_out(db, [order])[0]
    publish(out)
    return out


@router.get("", response_model=list[OrderOut])
def list_orders(
    db: DB,
    _: CurrentUser,
    status_: Annotated[list[OrderStatus] | None, Query(alias="status")] = None,
    table_id: int | None = None,
    limit: int = Query(default=200, ge=1, le=500),
):
    """Default: every active order, oldest first (the order they need handling in)."""
    q = select(Order).where(Order.status.in_(status_ or ACTIVE_STATUSES))
    if table_id is not None:
        q = q.join(DiningSession, DiningSession.id == Order.session_id).where(DiningSession.table_id == table_id)
    return orders_out(db, list(db.scalars(q.order_by(Order.created_at).limit(limit))))


@router.get("/{order_id}", response_model=OrderOut)
def get_order(order_id: int, db: DB, _: CurrentUser):
    order = db.get(Order, order_id)
    if order is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Order not found")
    return orders_out(db, [order])[0]


@router.post("", response_model=OrderOut, status_code=status.HTTP_201_CREATED)
def place_for_table(body: StaffOrderCreate, db: DB, user: StaffUser):
    table = db.get(RestaurantTable, body.table_id)
    if table is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Table not found")
    session = get_or_open_session(db, table)
    db.flush()
    order = create_order(
        db, session.id, body.items, note=body.special_instructions, source=OrderSource.WAITER, placed_by_id=user.id
    )
    db.commit()
    out = orders_out(db, [order])[0]
    publish(out, created=True)
    return out


@router.post("/{order_id}/accept", response_model=OrderOut)
def accept(order_id: int, db: DB, user: StaffUser):
    return _move(db, order_id, OrderStatus.ACCEPTED, user)


@router.post("/{order_id}/reject", response_model=OrderOut)
def reject(order_id: int, body: ReasonIn, db: DB, user: StaffUser):
    return _move(db, order_id, OrderStatus.REJECTED, user, body.reason.strip())


@router.post("/{order_id}/cancel", response_model=OrderOut)
def cancel(order_id: int, body: ReasonIn, db: DB, user: StaffUser):
    return _move(db, order_id, OrderStatus.CANCELLED, user, body.reason.strip())


@router.post("/{order_id}/start", response_model=OrderOut)
def start_cooking(order_id: int, db: DB, user: CurrentUser):
    # Phase 4.9 adds FEFO stock deduction here (409 when an ingredient is short).
    return _move(db, order_id, OrderStatus.PREPARING, user)


@router.post("/{order_id}/ready", response_model=OrderOut)
def ready(order_id: int, db: DB, user: CurrentUser):
    return _move(db, order_id, OrderStatus.READY, user)


@router.post("/{order_id}/served", response_model=OrderOut)
def served(order_id: int, db: DB, user: CurrentUser):
    return _move(db, order_id, OrderStatus.SERVED, user)


@router.put("/{order_id}/items", response_model=OrderOut)
def edit_items(order_id: int, body: OrderItemsIn, db: DB, user: StaffUser):
    order = _locked(db, order_id)
    replace_items(db, order, body.items, actor_id=user.id)
    db.commit()
    db.refresh(order)
    out = orders_out(db, [order])[0]
    publish(out)
    return out
