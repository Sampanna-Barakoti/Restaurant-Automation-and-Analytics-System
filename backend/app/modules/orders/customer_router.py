"""Customer (QR visit token) order endpoints. A customer only ever sees their own visit's orders."""

from fastapi import APIRouter, HTTPException, status
from sqlalchemy import func, select

from app.core.deps import DB, CustomerSession
from app.modules.orders.models import Order, OrderSource, OrderStatus
from app.modules.orders.schemas import CancelIn, OrderCreate, OrderOut
from app.modules.orders.service import create_order, orders_out, publish, transition
from app.modules.users.models import RoleName

router = APIRouter(prefix="/customer/orders", tags=["customer"])

MAX_PENDING_PER_VISIT = 3  # anti-spam: waiters must accept before more can be queued


@router.get("", response_model=list[OrderOut])
def my_orders(db: DB, session: CustomerSession):
    orders = db.scalars(select(Order).where(Order.session_id == session.id).order_by(Order.created_at.desc())).all()
    return orders_out(db, list(orders))


@router.post("", response_model=OrderOut, status_code=status.HTTP_201_CREATED)
def place_order(body: OrderCreate, db: DB, session: CustomerSession):
    pending = db.scalar(
        select(func.count()).where(Order.session_id == session.id, Order.status == OrderStatus.PENDING)
    )
    if pending >= MAX_PENDING_PER_VISIT:
        raise HTTPException(
            status.HTTP_429_TOO_MANY_REQUESTS,
            "Please wait for a waiter to confirm your earlier orders before placing another.",
        )
    order = create_order(
        db, session.id, body.items, note=body.special_instructions, source=OrderSource.CUSTOMER, placed_by_id=None
    )
    db.commit()
    out = orders_out(db, [order])[0]
    publish(out, created=True)
    return out


@router.post("/{order_id}/cancel", response_model=OrderOut)
def cancel_my_order(order_id: int, db: DB, session: CustomerSession, body: CancelIn | None = None):
    order = db.scalars(select(Order).where(Order.id == order_id).with_for_update()).first()
    if order is None or order.session_id != session.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Order not found")
    if order.status != OrderStatus.PENDING:
        raise HTTPException(
            status.HTTP_409_CONFLICT, "This order has already been confirmed. Please ask a waiter to change it."
        )
    reason = (body.reason if body else None) or "Cancelled by customer"
    transition(db, order, OrderStatus.CANCELLED, role=RoleName.CUSTOMER, actor_id=None, note=reason)
    db.commit()
    out = orders_out(db, [order])[0]
    publish(out)
    return out
