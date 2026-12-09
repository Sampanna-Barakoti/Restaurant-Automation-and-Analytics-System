import secrets
from datetime import UTC, datetime

from fastapi import APIRouter, HTTPException, status
from sqlalchemy import and_, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.config import settings
from app.core.deps import DB, AdminUser, CustomerSession, StaffUser
from app.core.security import create_customer_token
from app.modules.orders.models import Order, OrderStatus
from app.modules.tables.models import DiningSession, RestaurantTable, SessionStatus, TableStatus
from app.modules.tables.schemas import (
    CustomerSessionOut,
    CustomerVisitOut,
    SessionOut,
    TableCreate,
    TableOut,
    TableStatusUpdate,
    TableUpdate,
)
from app.modules.users.models import RoleName, User

router = APIRouter(prefix="/tables", tags=["tables"])
public_router = APIRouter(tags=["customer"])


# --- helpers ------------------------------------------------------------------

def _new_qr_token() -> str:
    return secrets.token_urlsafe(24)


def qr_url(token: str) -> str:
    return f"{settings.customer_app_url.rstrip('/')}/#/t/{token}"


def _query_tables():
    return (
        select(RestaurantTable, User.full_name, DiningSession.id)
        .outerjoin(User, User.id == RestaurantTable.assigned_waiter_id)
        .outerjoin(
            DiningSession,
            and_(DiningSession.table_id == RestaurantTable.id, DiningSession.status == SessionStatus.OPEN),
        )
        .order_by(RestaurantTable.number)
    )


def _to_out(table: RestaurantTable, waiter_name: str | None, session_id: int | None) -> TableOut:
    return TableOut(
        id=table.id,
        number=table.number,
        capacity=table.capacity,
        status=table.status,
        is_active=table.is_active,
        assigned_waiter_id=table.assigned_waiter_id,
        assigned_waiter_name=waiter_name,
        open_session_id=session_id,
        qr_url=qr_url(table.qr_token),
    )


def _table_out(db: Session, table_id: int) -> TableOut:
    row = db.execute(_query_tables().where(RestaurantTable.id == table_id)).first()
    if row is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Table not found")
    return _to_out(*row)


def _get_table(db: Session, table_id: int, *, lock: bool = False) -> RestaurantTable:
    q = select(RestaurantTable).where(RestaurantTable.id == table_id)
    table = db.scalars(q.with_for_update() if lock else q).first()
    if table is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Table not found")
    return table


def _open_session(db: Session, table_id: int) -> DiningSession | None:
    return db.scalars(
        select(DiningSession).where(DiningSession.table_id == table_id, DiningSession.status == SessionStatus.OPEN)
    ).first()


def _check_waiter(db: Session, waiter_id: int | None) -> None:
    if waiter_id is None:
        return
    waiter = db.get(User, waiter_id)
    if waiter is None or not waiter.is_active or waiter.role_name != RoleName.WAITER:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Assigned user must be an active waiter")


def get_or_open_session(db: Session, table: RestaurantTable) -> DiningSession:
    """One open visit per table. Two phones scanning at once both get the same visit:
    the partial unique index rejects the second insert and we return the winner's row."""
    if not table.is_active or table.status == TableStatus.OUT_OF_SERVICE:
        raise HTTPException(status.HTTP_409_CONFLICT, "This table is not taking orders right now")
    existing = _open_session(db, table.id)
    if existing:
        return existing
    try:
        with db.begin_nested():
            session = DiningSession(table_id=table.id)
            db.add(session)
            table.status = TableStatus.OCCUPIED
    except IntegrityError:
        session = _open_session(db, table.id)
        if session is None:
            raise
    return session


# --- staff endpoints --------------------------------------------------------------

@router.get("", response_model=list[TableOut])
def list_tables(db: DB, _: StaffUser, include_inactive: bool = False):
    q = _query_tables()
    if not include_inactive:
        q = q.where(RestaurantTable.is_active)
    return [_to_out(*row) for row in db.execute(q)]


@router.post("", response_model=TableOut, status_code=status.HTTP_201_CREATED)
def create_table(body: TableCreate, db: DB, _: AdminUser):
    _check_waiter(db, body.assigned_waiter_id)
    table = RestaurantTable(**body.model_dump(), qr_token=_new_qr_token())
    db.add(table)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status.HTTP_409_CONFLICT, f"Table {body.number} already exists")
    return _table_out(db, table.id)


@router.patch("/{table_id}", response_model=TableOut)
def update_table(table_id: int, body: TableUpdate, db: DB, _: AdminUser):
    table = _get_table(db, table_id, lock=True)
    changes = body.model_dump(exclude_unset=True)
    if "assigned_waiter_id" in changes:
        _check_waiter(db, changes["assigned_waiter_id"])
    if changes.get("is_active") is False and _open_session(db, table.id):
        raise HTTPException(status.HTTP_409_CONFLICT, "Close the table's open visit before deactivating it")
    for field, value in changes.items():
        setattr(table, field, value)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status.HTTP_409_CONFLICT, f"Table {body.number} already exists")
    return _table_out(db, table.id)


@router.post("/{table_id}/regenerate-qr", response_model=TableOut)
def regenerate_qr(table_id: int, db: DB, _: AdminUser):
    """Old printed QR codes stop working immediately."""
    table = _get_table(db, table_id, lock=True)
    table.qr_token = _new_qr_token()
    db.commit()
    return _table_out(db, table.id)


@router.patch("/{table_id}/status", response_model=TableOut)
def set_status(table_id: int, body: TableStatusUpdate, db: DB, _: StaffUser):
    table = _get_table(db, table_id, lock=True)
    if _open_session(db, table.id):
        raise HTTPException(status.HTTP_409_CONFLICT, "The table has an open visit; close it first")
    table.status = TableStatus(body.status)
    db.commit()
    return _table_out(db, table.id)


@router.post("/{table_id}/sessions", response_model=SessionOut)
def open_session(table_id: int, db: DB, _: StaffUser):
    """Waiter seats walk-in guests (e.g. without a phone). Returns the existing visit if one is open."""
    session = get_or_open_session(db, _get_table(db, table_id, lock=True))
    db.commit()
    return session


@router.post("/{table_id}/sessions/close", response_model=SessionOut)
def close_empty_session(table_id: int, db: DB, _: StaffUser):
    """For visits that never ordered (guests scanned and left). Visits with orders close through billing."""
    table = _get_table(db, table_id, lock=True)
    session = _open_session(db, table.id)
    if session is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "The table has no open visit")
    active_orders = db.scalar(
        select(func.count()).where(
            Order.session_id == session.id,
            Order.status.not_in([OrderStatus.REJECTED, OrderStatus.CANCELLED]),
        )
    )
    if active_orders:
        raise HTTPException(status.HTTP_409_CONFLICT, "This visit has orders; settle the bill to close it")
    session.status = SessionStatus.CLOSED
    session.closed_at = datetime.now(UTC)
    table.status = TableStatus.AVAILABLE
    db.commit()
    return session


# --- customer (QR) endpoints ----------------------------------------------------------

@public_router.post("/public/tables/{qr_token}/session", response_model=CustomerSessionOut)
def start_customer_session(qr_token: str, db: DB):
    """Called by the customer web app after the table QR is scanned. No login: the unguessable
    QR token identifies the table, and every customer order still needs a waiter's acceptance."""
    table = db.scalars(
        select(RestaurantTable).where(RestaurantTable.qr_token == qr_token).with_for_update()
    ).first()
    if table is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "This QR code is not valid. Please ask a waiter for help.")
    session = get_or_open_session(db, table)
    db.commit()
    return CustomerSessionOut(
        access_token=create_customer_token(session.id, table.id),
        session_id=session.id,
        table_id=table.id,
        table_number=table.number,
    )


@public_router.get("/customer/session", response_model=CustomerVisitOut)
def current_customer_session(session: CustomerSession, db: DB):
    table = db.get(RestaurantTable, session.table_id)
    return CustomerVisitOut.model_validate({**SessionOut.model_validate(session).model_dump(), "table_number": table.number})
