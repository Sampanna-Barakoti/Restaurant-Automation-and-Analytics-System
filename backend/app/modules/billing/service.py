"""Bill maths and settlement rules.

Order of calculation (rounded half-up to the paisa at each step):
  taxable_base   = subtotal - discount
  service_charge = taxable_base x service %
  VAT            = (taxable_base + service_charge) x VAT %   (service charge is VAT-able in Nepal)
  total          = taxable_base + service_charge + VAT
"""

from dataclasses import dataclass
from datetime import UTC, datetime
from decimal import ROUND_HALF_UP, Decimal

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.modules.billing.models import Bill, BillStatus, Payment, PaymentKind, RestaurantSettings
from app.modules.menu.models import MenuItem
from app.modules.orders.models import Order, OrderItem, OrderStatus
from app.modules.tables.models import DiningSession, RestaurantTable, SessionStatus, TableStatus
from app.modules.users.models import RoleName, User

CENT = Decimal("0.01")
UNSETTLED = (OrderStatus.PENDING, OrderStatus.ACCEPTED, OrderStatus.PREPARING, OrderStatus.READY)
BILLABLE = (OrderStatus.SERVED, OrderStatus.COMPLETED)


def money(x: Decimal) -> Decimal:
    return x.quantize(CENT, rounding=ROUND_HALF_UP)


@dataclass(frozen=True)
class Totals:
    service_charge: Decimal
    tax: Decimal
    total: Decimal


def compute(subtotal: Decimal, discount: Decimal, service_rate: Decimal, vat_rate: Decimal) -> Totals:
    base = subtotal - discount
    service = money(base * service_rate / 100)
    tax = money((base + service) * vat_rate / 100)
    return Totals(service, tax, base + service + tax)


def settings(db: Session) -> RestaurantSettings:
    return db.get(RestaurantSettings, 1)


def billable_subtotal(db: Session, session_id: int) -> Decimal:
    return db.scalar(
        select(func.coalesce(func.sum(OrderItem.unit_price * OrderItem.quantity), 0))
        .join(Order, Order.id == OrderItem.order_id)
        .where(Order.session_id == session_id, Order.status.in_(BILLABLE))
    )


def _check_all_served(db: Session, session_id: int) -> None:
    waiting = db.execute(
        select(Order.id, Order.status).where(Order.session_id == session_id, Order.status.in_(UNSETTLED))
    ).all()
    if waiting:
        detail = ", ".join(f"#{i} is {s.value}" for i, s in waiting)
        raise HTTPException(status.HTTP_409_CONFLICT, f"Serve or cancel these orders first: {detail}")


def recalc(bill: Bill, subtotal: Decimal) -> None:
    bill.subtotal = subtotal
    if bill.discount_amount > subtotal:
        bill.discount_amount = subtotal
    t = compute(subtotal, bill.discount_amount, bill.service_charge_rate, bill.vat_rate)
    bill.service_charge, bill.tax_amount, bill.total = t.service_charge, t.tax, t.total


def generate(db: Session, session: DiningSession, actor_id: int) -> Bill:
    """Creates the visit's bill, or refreshes it (new served orders, new rates) while nothing is paid."""
    if session.status != SessionStatus.OPEN:
        bill = db.scalars(select(Bill).where(Bill.session_id == session.id)).first()
        if bill is None:
            raise HTTPException(status.HTTP_409_CONFLICT, "This visit is closed")
        return bill
    _check_all_served(db, session.id)
    subtotal = billable_subtotal(db, session.id)
    if subtotal == 0:
        raise HTTPException(status.HTTP_409_CONFLICT, "Nothing has been served at this table yet")

    bill = db.scalars(select(Bill).where(Bill.session_id == session.id).with_for_update()).first()
    if bill is not None and bill.payments:
        return bill  # being settled: frozen (new orders are blocked meanwhile)
    s = settings(db)
    if bill is None:
        bill = Bill(session_id=session.id, discount_amount=Decimal(0), generated_by_id=actor_id)
        db.add(bill)
    bill.service_charge_rate, bill.vat_rate = s.service_charge_rate, s.vat_rate
    recalc(bill, subtotal)
    db.flush()
    return bill


def paid_amount(bill: Bill) -> Decimal:
    return sum(
        (p.amount if p.kind == PaymentKind.PAYMENT else -p.amount for p in bill.payments), Decimal(0)
    )


def ensure_current(db: Session, bill: Bill) -> None:
    """Before the first payment: the bill must still match what was served."""
    if bill.payments:
        return
    _check_all_served(db, bill.session_id)
    if billable_subtotal(db, bill.session_id) != bill.subtotal:
        raise HTTPException(
            status.HTTP_409_CONFLICT, "Orders changed since this bill was made. Refresh the bill and try again."
        )


def settle(db: Session, bill: Bill, user: User) -> list[Order]:
    """Fully paid: complete the orders, close the visit, send the table to cleaning.
    Returns the orders that changed so the caller can publish them."""
    from app.modules.orders.service import transition  # local import keeps module loading simple

    bill.status = BillStatus.PAID
    orders = list(db.scalars(
        select(Order).where(Order.session_id == bill.session_id, Order.status == OrderStatus.SERVED).with_for_update()
    ))
    for o in orders:
        transition(db, o, OrderStatus.COMPLETED, role=RoleName(user.role_name), actor_id=user.id,
                   note=f"Bill #{bill.id} paid")
    session = db.get(DiningSession, bill.session_id)
    session.status = SessionStatus.CLOSED
    session.closed_at = datetime.now(UTC)
    table = db.get(RestaurantTable, session.table_id)
    table.status = TableStatus.CLEANING
    return orders


def lines(db: Session, session_id: int) -> list[dict]:
    rows = db.execute(
        select(OrderItem.menu_item_id, MenuItem.name, OrderItem.unit_price, func.sum(OrderItem.quantity))
        .join(Order, Order.id == OrderItem.order_id)
        .join(MenuItem, MenuItem.id == OrderItem.menu_item_id)
        .where(Order.session_id == session_id, Order.status.in_(BILLABLE))
        .group_by(OrderItem.menu_item_id, MenuItem.name, OrderItem.unit_price)
        .order_by(MenuItem.name)
    ).all()
    return [
        {"menu_item_id": i, "name": n, "quantity": q, "unit_price": p, "line_total": p * q} for i, n, p, q in rows
    ]
