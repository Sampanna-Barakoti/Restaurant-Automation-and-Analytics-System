"""Suppliers and purchase orders (admin). Receiving a purchase order is the only way stock is bought in."""

from datetime import UTC, datetime
from decimal import ROUND_HALF_UP, Decimal
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.deps import DB, AdminUser
from app.modules.inventory import ledger
from app.modules.inventory.models import Ingredient
from app.modules.inventory.service import to_base, units_by_code
from app.modules.suppliers.models import PurchaseOrder, PurchaseOrderItem, PurchaseOrderStatus, Supplier
from app.modules.suppliers.schemas import (
    PurchaseCreate,
    PurchaseItemIn,
    PurchaseItemOut,
    PurchaseOut,
    PurchaseUpdate,
    SupplierIn,
    SupplierOut,
    SupplierUpdate,
)

router = APIRouter(tags=["purchasing"])
P = PurchaseOrderStatus
CENT, COST_STEP = Decimal("0.01"), Decimal("0.0001")


# --- suppliers ------------------------------------------------------------------------

def _commit_unique(db: Session) -> None:
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status.HTTP_409_CONFLICT, "A supplier with this name already exists")


@router.get("/suppliers", response_model=list[SupplierOut])
def list_suppliers(db: DB, _: AdminUser, include_inactive: bool = False):
    q = select(Supplier).order_by(Supplier.name)
    if not include_inactive:
        q = q.where(Supplier.is_active)
    return [SupplierOut.model_validate(s, from_attributes=True) for s in db.scalars(q)]


@router.post("/suppliers", response_model=SupplierOut, status_code=status.HTTP_201_CREATED)
def create_supplier(body: SupplierIn, db: DB, _: AdminUser):
    s = Supplier(**body.model_dump())
    db.add(s)
    _commit_unique(db)
    return SupplierOut.model_validate(s, from_attributes=True)


@router.patch("/suppliers/{supplier_id}", response_model=SupplierOut)
def update_supplier(supplier_id: int, body: SupplierUpdate, db: DB, _: AdminUser):
    s = db.get(Supplier, supplier_id)
    if s is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Supplier not found")
    for k, v in body.model_dump(exclude_unset=True).items():
        setattr(s, k, v)
    _commit_unique(db)
    return SupplierOut.model_validate(s, from_attributes=True)


# --- purchase orders ------------------------------------------------------------------

def _items(db: Session, lines: list[PurchaseItemIn]) -> list[PurchaseOrderItem]:
    """Validates ingredients and units now, so receiving can't fail later on a bad unit."""
    units = units_by_code(db)
    ings = {i.id: i for i in db.scalars(select(Ingredient).where(Ingredient.id.in_({x.ingredient_id for x in lines})))}
    out = []
    for x in lines:
        ing = ings.get(x.ingredient_id)
        if ing is None or not ing.is_active:
            raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Unknown or inactive ingredient {x.ingredient_id}")
        if x.unit_code not in units:
            raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Unknown unit '{x.unit_code}'")
        to_base(x.quantity, units[x.unit_code], units[ing.base_unit])  # 400 on mixed dimensions
        out.append(PurchaseOrderItem(ingredient_id=x.ingredient_id, quantity=x.quantity, unit_code=x.unit_code,
                                     unit_cost=x.unit_cost, expiry_date=x.expiry_date))
    return out


def _out(db: Session, po: PurchaseOrder) -> PurchaseOut:
    names = dict(db.execute(select(Ingredient.id, Ingredient.name).where(
        Ingredient.id.in_({i.ingredient_id for i in po.items}))).all())
    items = [
        PurchaseItemOut(id=i.id, ingredient_id=i.ingredient_id, ingredient_name=names[i.ingredient_id],
                        quantity=i.quantity, unit_code=i.unit_code, unit_cost=i.unit_cost,
                        line_total=(i.quantity * i.unit_cost).quantize(CENT, rounding=ROUND_HALF_UP),
                        expiry_date=i.expiry_date)
        for i in sorted(po.items, key=lambda x: x.id)
    ]
    return PurchaseOut(id=po.id, supplier_id=po.supplier_id, supplier_name=db.get(Supplier, po.supplier_id).name,
                       status=po.status, order_date=po.order_date, received_at=po.received_at, notes=po.notes,
                       items=items, total=sum((i.line_total for i in items), Decimal(0)))


def _locked_po(db: Session, po_id: int) -> PurchaseOrder:
    po = db.scalars(select(PurchaseOrder).where(PurchaseOrder.id == po_id).with_for_update()).first()
    if po is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Purchase order not found")
    return po


@router.get("/purchase-orders", response_model=list[PurchaseOut])
def list_purchases(
    db: DB, _: AdminUser, status_: Annotated[PurchaseOrderStatus | None, Query(alias="status")] = None, limit: int = 100
):
    q = select(PurchaseOrder).order_by(PurchaseOrder.created_at.desc()).limit(min(limit, 500))
    if status_:
        q = q.where(PurchaseOrder.status == status_)
    return [_out(db, po) for po in db.scalars(q)]


@router.post("/purchase-orders", response_model=PurchaseOut, status_code=status.HTTP_201_CREATED)
def create_purchase(body: PurchaseCreate, db: DB, user: AdminUser):
    supplier = db.get(Supplier, body.supplier_id)
    if supplier is None or not supplier.is_active:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Unknown or inactive supplier")
    po = PurchaseOrder(supplier_id=supplier.id, status=P.DRAFT, notes=body.notes, created_by_id=user.id,
                       items=_items(db, body.items))
    db.add(po)
    db.commit()
    return _out(db, po)


@router.patch("/purchase-orders/{po_id}", response_model=PurchaseOut)
def update_purchase(po_id: int, body: PurchaseUpdate, db: DB, _: AdminUser):
    po = _locked_po(db, po_id)
    if po.status not in (P.DRAFT, P.ORDERED):
        raise HTTPException(status.HTTP_409_CONFLICT, f"This purchase order is {po.status.value}")
    if body.status is not None and (body.status, po.status) not in {
        (P.ORDERED, P.DRAFT), (P.CANCELLED, P.DRAFT), (P.CANCELLED, P.ORDERED), (po.status, po.status)
    }:
        raise HTTPException(status.HTTP_409_CONFLICT, "Use 'receive' to mark it received")
    if body.items is not None:
        po.items.clear()
        db.flush()
        po.items.extend(_items(db, body.items))
    if body.notes is not None:
        po.notes = body.notes
    if body.status is not None:
        po.status = body.status
    db.commit()
    return _out(db, po)


@router.post("/purchase-orders/{po_id}/receive", response_model=PurchaseOut)
def receive_purchase(po_id: int, db: DB, user: AdminUser):
    """Books every line into stock as a batch, converted to the ingredient's base unit."""
    po = _locked_po(db, po_id)
    if po.status not in (P.DRAFT, P.ORDERED):
        raise HTTPException(status.HTTP_409_CONFLICT, f"This purchase order is {po.status.value}")
    units = units_by_code(db)
    ings = ledger.lock_ingredients(db, [i.ingredient_id for i in po.items])
    for item in po.items:
        ing = ings[item.ingredient_id]
        qty = to_base(item.quantity, units[item.unit_code], units[ing.base_unit])
        cost = (item.quantity * item.unit_cost / qty).quantize(COST_STEP, rounding=ROUND_HALF_UP)
        ledger.receive(db, ing, qty, cost, user_id=user.id, expiry=item.expiry_date, po_item_id=item.id,
                       note=f"Purchase order #{po.id}")
    po.status = P.RECEIVED
    po.received_at = datetime.now(UTC)
    db.commit()
    return _out(db, po)
