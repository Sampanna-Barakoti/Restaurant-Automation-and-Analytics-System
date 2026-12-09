"""Sales, profit and ingredient analytics for the admin dashboard. Read only; no tables of its own.

Definitions (docs/PLAN.md section 8):
- Only COMPLETED orders (bill paid) count. An order belongs to the local day it was placed
  (settings.restaurant_tz), not the UTC day.
- Revenue = quantity x price snapshot per line, before bill discount, service charge and VAT.
- Ingredient cost = the order lines' CONSUMPTION ledger rows, i.e. the actual FEFO batch costs.
- Gross profit = revenue - ingredient cost. Net profit is not reported.
- `category` / `item` filters narrow the sold lines; discounts, refunds and waste are period totals.
"""

from dataclasses import dataclass
from datetime import date, datetime, timedelta
from decimal import Decimal
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import Select, distinct, func, literal, select
from sqlalchemy.orm import Session

from app.core import clock
from app.core.config import settings
from app.core.deps import DB, AdminUser
from app.modules.analytics.schemas import (
    CategoryStats, Granularity, IngredientStats, ItemStats, Summary, TrendPoint, VegSplit,
)
from app.modules.billing.models import Bill, BillStatus, Payment, PaymentKind
from app.modules.inventory.models import Ingredient, MovementType, StockMovement
from app.modules.menu.models import MenuCategory, MenuItem
from app.modules.orders.models import Order, OrderItem, OrderStatus
from app.modules.waste.models import WasteRecord

router = APIRouter(prefix="/analytics", tags=["analytics"])
ZERO = literal(Decimal(0))
MAX_DAYS = 366 * 3


@dataclass
class Filters:
    start: datetime
    end: datetime
    first_day: date
    last_day: date
    category: int | None
    item: int | None


def filters(
    from_: Annotated[date | None, Query(alias="from")] = None,
    to: date | None = None,
    category: int | None = None,
    item: int | None = None,
) -> Filters:
    """Inclusive local dates; default today."""
    first = from_ or clock.today()
    last = to or from_ or clock.today()
    if last < first:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "'to' is before 'from'")
    if (last - first).days >= MAX_DAYS:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Pick a range of at most 3 years")
    start, end = clock.day_range(first, last)
    return Filters(start, end, first, last, category, item)


F = Annotated[Filters, Depends(filters)]


def _local(ts):
    return func.timezone(settings.restaurant_tz, ts)


def _lines(f: Filters):
    """One row per sold line of a completed order in range, with its ledger cost (NULL = no ledger rows)."""
    cost = (
        select(StockMovement.order_item_id.label("order_item_id"),
               func.sum(-StockMovement.quantity * StockMovement.unit_cost).label("cost"))
        .where(StockMovement.movement_type == MovementType.CONSUMPTION, StockMovement.order_item_id.is_not(None))
        .group_by(StockMovement.order_item_id)
        .subquery()
    )
    q: Select = (
        select(
            OrderItem.id.label("id"), OrderItem.order_id, OrderItem.menu_item_id, MenuItem.category_id,
            MenuItem.is_vegetarian, OrderItem.quantity,
            (OrderItem.quantity * OrderItem.unit_price).label("revenue"),
            cost.c.cost, _local(Order.created_at).label("local_at"),
        )
        .join(Order, Order.id == OrderItem.order_id)
        .join(MenuItem, MenuItem.id == OrderItem.menu_item_id)
        .outerjoin(cost, cost.c.order_item_id == OrderItem.id)
        .where(Order.status == OrderStatus.COMPLETED, Order.created_at >= f.start, Order.created_at < f.end)
    )
    if f.category is not None:
        q = q.where(MenuItem.category_id == f.category)
    if f.item is not None:
        q = q.where(OrderItem.menu_item_id == f.item)
    return q.subquery()


def _totals(ln):
    """Aggregate columns shared by summary, trend and items."""
    return (
        func.count(distinct(ln.c.order_id)),
        func.coalesce(func.sum(ln.c.quantity), 0),
        func.coalesce(func.sum(ln.c.revenue), ZERO),
        func.coalesce(func.sum(ln.c.cost), ZERO),
        func.count().filter(ln.c.cost.is_(None)),
    )


def _sum(db: Session, col, *where) -> Decimal:
    return db.scalar(select(func.coalesce(func.sum(col), ZERO)).where(*where))


@router.get("/summary", response_model=Summary)
def summary(db: DB, _: AdminUser, f: F):
    ln = _lines(f)
    orders, items, revenue, cost, uncosted, veg_items, veg_rev = db.execute(select(
        *_totals(ln),
        func.coalesce(func.sum(ln.c.quantity).filter(ln.c.is_vegetarian), 0),
        func.coalesce(func.sum(ln.c.revenue).filter(ln.c.is_vegetarian), ZERO),
    )).one()
    return Summary(
        orders=orders, items_sold=items, revenue=revenue, ingredient_cost=cost, gross_profit=revenue - cost,
        gross_margin_pct=(revenue - cost) * 100 / revenue if revenue else None,
        avg_order_value=revenue / orders if orders else None,
        veg=VegSplit(items=veg_items, revenue=veg_rev),
        non_veg=VegSplit(items=items - veg_items, revenue=revenue - veg_rev),
        uncosted_lines=uncosted,
        discounts=_sum(db, Bill.discount_amount, Bill.status.in_([BillStatus.PAID, BillStatus.REFUNDED]),
                       Bill.generated_at >= f.start, Bill.generated_at < f.end),
        refunds=_sum(db, Payment.amount, Payment.kind == PaymentKind.REFUND,
                     Payment.created_at >= f.start, Payment.created_at < f.end),
        waste_cost=_sum(db, WasteRecord.cost, WasteRecord.recorded_at >= f.start, WasteRecord.recorded_at < f.end),
    )


def _bucket(d: date, g: Granularity) -> date:
    return {"day": d, "week": d - timedelta(days=d.weekday()), "month": d.replace(day=1)}[g]


def _next(d: date, g: Granularity) -> date:
    if g == "month":
        return (d.replace(day=28) + timedelta(days=4)).replace(day=1)
    return d + timedelta(days=7 if g == "week" else 1)


@router.get("/trend", response_model=list[TrendPoint])
def trend(db: DB, _: AdminUser, f: F, granularity: Granularity = "day"):
    """One point per period in range, empty periods included."""
    ln = _lines(f)
    period = func.date_trunc(granularity, ln.c.local_at)
    sales = {p.date(): row for p, *row in db.execute(select(period, *_totals(ln)).group_by(period))}
    wperiod = func.date_trunc(granularity, _local(WasteRecord.recorded_at))
    waste = {p.date(): c for p, c in db.execute(
        select(wperiod, func.sum(WasteRecord.cost))
        .where(WasteRecord.recorded_at >= f.start, WasteRecord.recorded_at < f.end).group_by(wperiod))}
    points, d = [], _bucket(f.first_day, granularity)
    while d <= f.last_day:
        orders, items, revenue, cost, _uncosted = sales.get(d, (0, 0, Decimal(0), Decimal(0), 0))
        points.append(TrendPoint(period=d, orders=orders, items_sold=items, revenue=revenue, ingredient_cost=cost,
                                 gross_profit=revenue - cost, waste_cost=waste.get(d, Decimal(0))))
        d = _next(d, granularity)
    return points


def _item_stats(db: Session, f: Filters) -> list[ItemStats]:
    ln = _lines(f)
    sold = {mid: row for mid, *row in db.execute(select(ln.c.menu_item_id, *_totals(ln)).group_by(ln.c.menu_item_id))}
    menu = select(MenuItem, MenuCategory.name).join(MenuCategory, MenuCategory.id == MenuItem.category_id)
    # Every current dish (so never-ordered ones show as the lowest sellers) plus retired ones that sold.
    menu = menu.where(MenuItem.is_active | MenuItem.id.in_(list(sold)))
    if f.category is not None:
        menu = menu.where(MenuItem.category_id == f.category)
    if f.item is not None:
        menu = menu.where(MenuItem.id == f.item)
    out = []
    for m, cat in db.execute(menu):
        orders, qty, revenue, cost, uncosted = sold.get(m.id, (0, 0, Decimal(0), Decimal(0), 0))
        out.append(ItemStats(menu_item_id=m.id, name=m.name, category_id=m.category_id, category_name=cat,
                             is_vegetarian=m.is_vegetarian, quantity=qty, orders=orders, revenue=revenue,
                             ingredient_cost=cost, gross_profit=revenue - cost, uncosted_lines=uncosted))
    return sorted(out, key=lambda s: (-s.quantity, -s.revenue, s.name))


@router.get("/items", response_model=list[ItemStats])
def items(db: DB, _: AdminUser, f: F):
    """Dishes from best to worst seller (quantity, then revenue); unsold dishes last."""
    return _item_stats(db, f)


@router.get("/categories", response_model=list[CategoryStats])
def categories(db: DB, _: AdminUser, f: F):
    out: dict[int, CategoryStats] = {}
    for s in _item_stats(db, f):
        c = out.setdefault(s.category_id, CategoryStats(
            category_id=s.category_id, category_name=s.category_name, quantity=0, veg_quantity=0,
            revenue=Decimal(0), ingredient_cost=Decimal(0), gross_profit=Decimal(0)))
        c.quantity += s.quantity
        c.veg_quantity += s.quantity if s.is_vegetarian else 0
        c.revenue += s.revenue
        c.ingredient_cost += s.ingredient_cost
        c.gross_profit += s.gross_profit
    return sorted(out.values(), key=lambda c: (-c.revenue, c.category_name))


@router.get("/ingredients", response_model=list[IngredientStats])
def ingredients(db: DB, _: AdminUser, f: F):
    """What the period's completed orders used, and what was written off, per ingredient."""
    ln = _lines(f)
    used = {i: (q, c) for i, q, c in db.execute(
        select(StockMovement.ingredient_id, func.sum(-StockMovement.quantity),
               func.sum(-StockMovement.quantity * StockMovement.unit_cost))
        .join(ln, ln.c.id == StockMovement.order_item_id)
        .where(StockMovement.movement_type == MovementType.CONSUMPTION)
        .group_by(StockMovement.ingredient_id))}
    wasted = {i: (q, c) for i, q, c in db.execute(
        select(StockMovement.ingredient_id, func.sum(-StockMovement.quantity),
               func.sum(-StockMovement.quantity * StockMovement.unit_cost))
        .where(StockMovement.movement_type == MovementType.WASTE,
               StockMovement.created_at >= f.start, StockMovement.created_at < f.end)
        .group_by(StockMovement.ingredient_id))}
    ids = used.keys() | wasted.keys()
    zero = (Decimal(0), Decimal(0))
    out = [
        IngredientStats(ingredient_id=i.id, name=i.name, unit=i.base_unit,
                        used_qty=used.get(i.id, zero)[0], used_cost=used.get(i.id, zero)[1],
                        wasted_qty=wasted.get(i.id, zero)[0], wasted_cost=wasted.get(i.id, zero)[1],
                        current_stock=i.current_stock, min_stock_level=i.min_stock_level)
        for i in db.scalars(select(Ingredient).where(Ingredient.is_active | Ingredient.id.in_(ids)))
    ]
    return sorted(out, key=lambda s: (-s.used_cost, -s.wasted_cost, s.name))
