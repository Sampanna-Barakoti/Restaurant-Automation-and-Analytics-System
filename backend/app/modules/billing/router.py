"""Settings, bills, discounts (admin only), payments and refunds (admin only)."""

from datetime import date, datetime, time, timedelta
from decimal import Decimal
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.deps import DB, AdminUser, CurrentUser, CustomerSession, StaffUser
from app.modules.billing import service as svc
from app.modules.billing.models import Bill, BillStatus, Payment, PaymentKind
from app.modules.billing.schemas import (
    BillLineOut,
    BillOut,
    DiscountIn,
    PaymentIn,
    PaymentOut,
    RefundIn,
    SettingsOut,
    SettingsUpdate,
)
from app.modules.orders.service import orders_out, publish
from app.modules.realtime.hub import hub, session_channel, staff_channel
from app.modules.tables.models import DiningSession, RestaurantTable
from app.modules.users.models import User

router = APIRouter(tags=["billing"])


def bill_out(db: Session, bill: Bill) -> BillOut:
    table_number = db.scalar(
        select(RestaurantTable.number)
        .join(DiningSession, DiningSession.table_id == RestaurantTable.id)
        .where(DiningSession.id == bill.session_id)
    )
    names = dict(db.execute(select(User.id, User.full_name).where(
        User.id.in_({p.received_by_id for p in bill.payments}))).all())
    paid = svc.paid_amount(bill)
    return BillOut(
        id=bill.id,
        session_id=bill.session_id,
        table_number=table_number,
        status=bill.status,
        lines=[BillLineOut(**line) for line in svc.lines(db, bill.session_id)],
        subtotal=bill.subtotal,
        discount_amount=bill.discount_amount,
        discount_reason=bill.discount_reason,
        service_charge_rate=bill.service_charge_rate,
        service_charge=bill.service_charge,
        vat_rate=bill.vat_rate,
        tax_amount=bill.tax_amount,
        total=bill.total,
        paid=paid,
        due=bill.total - paid if bill.status in (BillStatus.UNPAID, BillStatus.PARTIALLY_PAID) else Decimal(0),
        payments=[
            PaymentOut(id=p.id, kind=p.kind, method=p.method, amount=p.amount, reference=p.reference,
                       received_by_name=names.get(p.received_by_id, ""), created_at=p.created_at)
            for p in sorted(bill.payments, key=lambda x: x.id)
        ],
        generated_at=bill.generated_at,
    )


def _done(db: Session, bill: Bill) -> BillOut:
    db.commit()
    db.refresh(bill)
    out = bill_out(db, bill)
    hub.publish({staff_channel(), session_channel(bill.session_id)},
                {"type": "bill.updated", "bill": out.model_dump(mode="json")})
    return out


def _locked_bill(db: Session, bill_id: int) -> Bill:
    bill = db.scalars(select(Bill).where(Bill.id == bill_id).with_for_update()).first()
    if bill is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Bill not found")
    return bill


# --- settings ---------------------------------------------------------------------

@router.get("/settings", response_model=SettingsOut)
def get_settings(db: DB, _: CurrentUser):
    return svc.settings(db)


@router.patch("/settings", response_model=SettingsOut)
def update_settings(body: SettingsUpdate, db: DB, _: AdminUser):
    s = svc.settings(db)
    for k, v in body.model_dump(exclude_unset=True, exclude_none=True).items():
        setattr(s, k, v)
    db.commit()
    return s


# --- bills ------------------------------------------------------------------------

@router.post("/sessions/{session_id}/bill", response_model=BillOut)
def generate_bill(session_id: int, db: DB, user: StaffUser):
    session = db.scalars(select(DiningSession).where(DiningSession.id == session_id).with_for_update()).first()
    if session is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Visit not found")
    return _done(db, svc.generate(db, session, user.id))


@router.get("/bills", response_model=list[BillOut])
def list_bills(
    db: DB, _: AdminUser, from_: Annotated[date | None, Query(alias="from")] = None, to: date | None = None
):
    """Bills generated between two dates (inclusive), newest first. Default: today."""
    start = datetime.combine(from_ or date.today(), time.min).astimezone()
    end = datetime.combine((to or from_ or date.today()) + timedelta(days=1), time.min).astimezone()
    bills = db.scalars(
        select(Bill).where(Bill.generated_at >= start, Bill.generated_at < end).order_by(Bill.generated_at.desc())
    )
    return [bill_out(db, b) for b in bills]


@router.get("/bills/{bill_id}", response_model=BillOut)
def get_bill(bill_id: int, db: DB, _: StaffUser):
    bill = db.get(Bill, bill_id)
    if bill is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Bill not found")
    return bill_out(db, bill)


@router.get("/customer/bill", response_model=BillOut | None)
def my_bill(db: DB, session: CustomerSession):
    bill = db.scalars(select(Bill).where(Bill.session_id == session.id)).first()
    return bill_out(db, bill) if bill else None


@router.post("/bills/{bill_id}/discount", response_model=BillOut)
def discount(bill_id: int, body: DiscountIn, db: DB, user: AdminUser):
    bill = _locked_bill(db, bill_id)
    if bill.payments:
        raise HTTPException(status.HTTP_409_CONFLICT, "A payment has been taken; discounts must come first")
    amount = body.amount if body.amount is not None else svc.money(bill.subtotal * body.percent / 100)
    if amount > bill.subtotal:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Discount cannot exceed the subtotal")
    bill.discount_amount = amount
    bill.discount_reason = body.reason.strip() if amount else None
    bill.discount_by_id = user.id if amount else None
    svc.recalc(bill, bill.subtotal)
    return _done(db, bill)


@router.post("/bills/{bill_id}/payments", response_model=BillOut)
def pay(bill_id: int, body: PaymentIn, db: DB, user: StaffUser):
    bill = _locked_bill(db, bill_id)
    if bill.status not in (BillStatus.UNPAID, BillStatus.PARTIALLY_PAID):
        raise HTTPException(status.HTTP_409_CONFLICT, f"This bill is {bill.status.value}")
    svc.ensure_current(db, bill)
    due = bill.total - svc.paid_amount(bill)
    if body.amount > due:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Only {due} is due. Give change for cash.")
    bill.payments.append(Payment(kind=PaymentKind.PAYMENT, method=body.method, amount=body.amount,
                                 reference=(body.reference or "").strip() or None, received_by_id=user.id))
    completed = []
    if body.amount == due:
        completed = svc.settle(db, bill, user)
    else:
        bill.status = BillStatus.PARTIALLY_PAID
    out = _done(db, bill)
    for o in orders_out(db, completed):
        publish(o)
    return out


@router.post("/bills/{bill_id}/refund", response_model=BillOut)
def refund(bill_id: int, body: RefundIn, db: DB, user: AdminUser):
    """Money only: stock is never restored by a refund."""
    bill = _locked_bill(db, bill_id)
    paid = svc.paid_amount(bill)
    if body.amount > paid:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Only {paid} has been paid on this bill")
    bill.payments.append(Payment(kind=PaymentKind.REFUND, method=body.method, amount=body.amount,
                                 reference=f"Refund: {body.reason.strip()}"[:120], received_by_id=user.id))
    if body.amount == paid:
        bill.status = BillStatus.REFUNDED
    return _done(db, bill)
