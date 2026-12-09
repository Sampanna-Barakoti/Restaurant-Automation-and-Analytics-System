"""Seed a SEPARATE demo database with 180 days of synthetic restaurant history, for ML demos.

    python -m scripts.seed_demo            # create and seed restaurant_demo (refuses if it already has orders)
    python -m scripts.seed_demo --reset    # wipe the demo database first
    python -m scripts.seed_demo --days 90

The database is DEMO_DATABASE_URL, or DATABASE_URL with its name changed to <name>_demo. Anything whose name
does not end in "_demo" is refused, so real data is never touched. To use it, run the API with
DATABASE_URL pointing at it: every app then shows DEMO DATA (GET /api/v1/meta).

The data is synthetic but moves through the real code paths: orders go through the state machine, cooking
deducts stock FEFO through the ledger, bills are computed and settled by the billing service, and waste is
costed from batches. Only timestamps are rewritten afterwards, onto a simulated clock. Fixed random seed, so
every run produces the same history. Built-in patterns (for the ML phase to find, not to be reported as
findings about a real restaurant): busier Fri/Sat and dinners, slow growth, dishes often ordered together.
"""

import argparse
import os
import random
import secrets
import sys
from collections import defaultdict
from datetime import UTC, date, datetime, time, timedelta
from decimal import Decimal

from dotenv import load_dotenv
from sqlalchemy import create_engine, make_url, text

load_dotenv()


def demo_url() -> str:
    url = os.environ.get("DEMO_DATABASE_URL")
    if not url:
        base = make_url(os.environ["DATABASE_URL"])
        url = base.set(database=f"{base.database}_demo").render_as_string(hide_password=False)
    if not (make_url(url).database or "").endswith("_demo"):
        sys.exit("Refusing: the demo database name must end in _demo.")
    return url


URL = demo_url()
os.environ["DATABASE_URL"] = URL  # before app modules build their engine

from alembic import command  # noqa: E402
from alembic.config import Config  # noqa: E402
from fastapi import HTTPException  # noqa: E402
from sqlalchemy import func, select  # noqa: E402
from sqlalchemy.orm import Session  # noqa: E402

from app.core.clock import TZ  # noqa: E402
from app.core.db import engine  # noqa: E402
from app.core.security import hash_password  # noqa: E402
from app.modules.billing import service as billing  # noqa: E402
from app.modules.billing.models import Bill, Payment, PaymentKind, PaymentMethod  # noqa: E402
from app.modules.inventory import ledger  # noqa: E402
from app.modules.inventory.models import Ingredient, MovementType, StockBatch  # noqa: E402
from app.modules.menu.models import MenuCategory, MenuItem, RecipeIngredient  # noqa: E402
from app.modules.orders import service as orders  # noqa: E402
from app.modules.orders.models import Order, OrderSource, OrderStatus as S  # noqa: E402
from app.modules.orders.schemas import OrderLineIn  # noqa: E402
from app.modules.suppliers.models import PurchaseOrder, PurchaseOrderItem, PurchaseOrderStatus, Supplier  # noqa: E402
from app.modules.tables.models import DiningSession, RestaurantTable, SessionStatus, TableStatus  # noqa: E402
from app.modules.users.models import Role, RoleName, User  # noqa: E402
from app.modules.waste.models import WasteReason, WasteRecord, WasteType  # noqa: E402

D = Decimal
rng = random.Random(2026)

# --- the restaurant -------------------------------------------------------------------------------------

# name: (base unit, cost per base unit in NPR, shelf life in days or None, supplier)
INGREDIENTS = {
    "Chicken": ("g", "0.60", 4, "Valley Meats"), "Buff meat": ("g", "0.55", 4, "Valley Meats"),
    "Paneer": ("g", "1.10", 6, "Himalayan Dairy"), "Milk": ("ml", "0.11", 4, "Himalayan Dairy"),
    "Yogurt": ("g", "0.18", 6, "Himalayan Dairy"), "Egg": ("pcs", "18", 14, "Valley Meats"),
    "Cabbage": ("g", "0.06", 5, "Kalimati Fresh"), "Tomato": ("g", "0.10", 5, "Kalimati Fresh"),
    "Onion": ("g", "0.08", 14, "Kalimati Fresh"), "Potato": ("g", "0.05", 14, "Kalimati Fresh"),
    "Mushroom": ("g", "0.40", 4, "Kalimati Fresh"), "Lemon": ("pcs", "8", 10, "Kalimati Fresh"),
    "Flour": ("g", "0.08", None, "Bhatbhateni Wholesale"), "Rice": ("g", "0.15", None, "Bhatbhateni Wholesale"),
    "Lentils": ("g", "0.16", None, "Bhatbhateni Wholesale"), "Noodles": ("g", "0.20", None, "Bhatbhateni Wholesale"),
    "Spice mix": ("g", "0.80", None, "Bhatbhateni Wholesale"), "Cooking oil": ("ml", "0.25", None, "Bhatbhateni Wholesale"),
    "Sugar": ("g", "0.10", None, "Bhatbhateni Wholesale"), "Tea leaves": ("g", "1.20", None, "Bhatbhateni Wholesale"),
    "Coffee": ("g", "3.00", None, "Bhatbhateni Wholesale"), "Coke (bottle)": ("pcs", "45", None, "Bhatbhateni Wholesale"),
}

# name: (category, price, veg, popularity weight, {ingredient: qty per portion in base unit})
DISHES = {
    "Chicken Momo": ("Momo", 280, False, 14, {"Chicken": 120, "Flour": 80, "Onion": 20, "Spice mix": 5, "Cooking oil": 5}),
    "Buff Momo": ("Momo", 250, False, 10, {"Buff meat": 120, "Flour": 80, "Onion": 20, "Spice mix": 5, "Cooking oil": 5}),
    "Veg Momo": ("Momo", 200, True, 8, {"Cabbage": 100, "Flour": 80, "Onion": 20, "Spice mix": 5, "Cooking oil": 5}),
    "Jhol Momo": ("Momo", 320, False, 6, {"Chicken": 120, "Flour": 80, "Tomato": 60, "Spice mix": 8, "Cooking oil": 10}),
    "Chicken Chowmein": ("Noodles", 260, False, 8,
                         {"Noodles": 150, "Chicken": 80, "Cabbage": 50, "Onion": 30, "Cooking oil": 15, "Spice mix": 4}),
    "Veg Chowmein": ("Noodles", 200, True, 6, {"Noodles": 150, "Cabbage": 80, "Onion": 30, "Cooking oil": 15, "Spice mix": 4}),
    "Thukpa": ("Noodles", 240, False, 6, {"Noodles": 120, "Chicken": 60, "Cabbage": 40, "Tomato": 40, "Spice mix": 5}),
    "Veg Dal Bhat": ("Mains", 350, True, 8,
                     {"Rice": 200, "Lentils": 60, "Potato": 80, "Cabbage": 60, "Cooking oil": 15, "Spice mix": 6}),
    "Chicken Dal Bhat": ("Mains", 450, False, 7,
                         {"Rice": 200, "Lentils": 60, "Chicken": 150, "Potato": 50, "Cooking oil": 20, "Spice mix": 8}),
    "Chicken Biryani": ("Mains", 420, False, 5,
                        {"Rice": 220, "Chicken": 150, "Onion": 50, "Yogurt": 40, "Cooking oil": 20, "Spice mix": 10}),
    "Paneer Butter Masala": ("Mains", 380, True, 4,
                             {"Paneer": 150, "Tomato": 100, "Onion": 40, "Milk": 50, "Cooking oil": 20, "Spice mix": 8}),
    "Chicken Sekuwa": ("Snacks", 400, False, 0, {"Chicken": 220, "Onion": 30, "Spice mix": 10, "Cooking oil": 10, "Lemon": 1}),
    "Aloo Sadeko": ("Snacks", 150, True, 0, {"Potato": 200, "Onion": 30, "Spice mix": 5, "Cooking oil": 10}),
    "Samosa (2 pcs)": ("Snacks", 80, True, 0, {"Flour": 60, "Potato": 100, "Cooking oil": 30, "Spice mix": 4}),
    "French Fries": ("Snacks", 180, True, 0, {"Potato": 250, "Cooking oil": 40}),
    "Hot and Sour Soup": ("Soups", 180, False, 0, {"Chicken": 50, "Mushroom": 40, "Cabbage": 40, "Spice mix": 4, "Egg": 1}),
    "Mushroom Soup": ("Soups", 200, True, 0, {"Mushroom": 120, "Milk": 100, "Onion": 20}),
    "Masala Tea": ("Drinks", 60, True, 0, {"Milk": 120, "Tea leaves": 5, "Sugar": 10, "Spice mix": 1}),
    "Coffee": ("Drinks", 120, True, 0, {"Milk": 150, "Coffee": 10, "Sugar": 10}),
    "Sweet Lassi": ("Drinks", 150, True, 0, {"Yogurt": 250, "Sugar": 25}),
    "Coke": ("Drinks", 90, True, 0, {"Coke (bottle)": 1}),
    "Lemon Soda": ("Drinks", 100, True, 0, {"Lemon": 1, "Sugar": 20}),
    "Juju Dhau": ("Desserts", 120, True, 0, {"Milk": 200, "Sugar": 30}),
    "Gulab Jamun": ("Desserts", 120, True, 0, {"Milk": 100, "Flour": 30, "Sugar": 50, "Cooking oil": 20}),
}
CATEGORY_ORDER = ["Momo", "Noodles", "Mains", "Snacks", "Soups", "Drinks", "Desserts"]

# Dish -> [(companion, probability)] per person: the co-purchase patterns basket analysis should recover.
COMPANIONS = {
    "Chicken Momo": [("Coke", 0.35), ("Hot and Sour Soup", 0.15)],
    "Buff Momo": [("Coke", 0.30), ("Hot and Sour Soup", 0.12)],
    "Veg Momo": [("Lemon Soda", 0.30)],
    "Jhol Momo": [("Coke", 0.20)],
    "Chicken Chowmein": [("Coke", 0.30)],
    "Veg Chowmein": [("Lemon Soda", 0.25)],
    "Thukpa": [("Masala Tea", 0.40)],
    "Veg Dal Bhat": [("Sweet Lassi", 0.30), ("Juju Dhau", 0.20)],
    "Chicken Dal Bhat": [("Sweet Lassi", 0.25), ("Juju Dhau", 0.15)],
    "Chicken Biryani": [("Sweet Lassi", 0.40)],
    "Paneer Butter Masala": [("Gulab Jamun", 0.25), ("Sweet Lassi", 0.20)],
}
DRINKS = ["Masala Tea", "Coffee", "Coke", "Lemon Soda", "Sweet Lassi"]
MAINS = [d for d, v in DISHES.items() if v[3] > 0]

# --- the simulated clock ----------------------------------------------------------------------------------

# Rows written in a step get its simulated time: (table, id column, timestamp columns).
STAMPED = [
    ("dining_sessions", "id", ["opened_at"]),
    ("orders", "id", ["created_at", "updated_at"]),
    ("order_status_history", "id", ["changed_at"]),
    ("stock_movements", "id", ["created_at"]),
    ("stock_batches", "id", ["received_at"]),
    ("bills", "id", ["generated_at", "updated_at"]),
    ("payments", "id", ["created_at"]),
    ("waste_records", "id", ["recorded_at"]),
    ("purchase_orders", "id", ["created_at"]),
]
_MAX_IDS = text("SELECT " + ", ".join(f"(SELECT coalesce(max({c}), 0) FROM {t})" for t, c, _ in STAMPED))


class at:
    """`with at(db, when): ...` stamps every row the block inserts with `when` instead of the real clock."""

    def __init__(self, db: Session, when: datetime):
        self.db, self.when = db, when

    def __enter__(self):
        self.db.flush()
        self.before = self.db.execute(_MAX_IDS).one()

    def __exit__(self, exc_type, *_):
        if exc_type:
            return
        self.db.flush()
        for (table, idcol, cols), last in zip(STAMPED, self.before):
            sets = ", ".join(f"{c} = :w" for c in cols)
            self.db.execute(text(f"UPDATE {table} SET {sets} WHERE {idcol} > :last"), {"w": self.when, "last": last})


def local(day: date, hour: float) -> datetime:
    return datetime.combine(day, time(), TZ) + timedelta(hours=hour)


# --- setup ------------------------------------------------------------------------------------------------

def prepare_database(reset: bool) -> None:
    u = make_url(URL)
    admin = create_engine(u.set(database="postgres"), isolation_level="AUTOCOMMIT")
    with admin.connect() as c:
        if not c.scalar(text("SELECT 1 FROM pg_database WHERE datname = :n"), {"n": u.database}):
            c.execute(text(f'CREATE DATABASE "{u.database}"'))
            print(f"Created database {u.database}")
    admin.dispose()
    if reset:
        with engine.begin() as c:
            c.execute(text("DROP SCHEMA public CASCADE; CREATE SCHEMA public"))
        print(f"Wiped {u.database}")
    cfg = Config("alembic.ini")
    cfg.set_main_option("sqlalchemy.url", URL.replace("%", "%%"))
    command.upgrade(cfg, "head")


def staff(db: Session) -> dict[str, list[User]]:
    """Demo staff with random passwords nobody knows. Create your own admin with python -m app.create_admin."""
    roles = {r.name: r for r in db.scalars(select(Role))}
    pw = hash_password(secrets.token_urlsafe(24))
    people = {"admin": ["Demo Manager"], "waiter": ["Sita Waiter", "Ram Waiter", "Gita Waiter"],
              "kitchen": ["Hari Cook", "Maya Cook"]}
    out = defaultdict(list)
    for role, names in people.items():
        for n in names:
            u = User(full_name=n, email=f"{n.lower().replace(' ', '.')}@demo.local", password_hash=pw,
                     role=roles[role])
            db.add(u)
            out[role].append(u)
    db.flush()
    return out


def build_restaurant(db: Session):
    suppliers = {n: Supplier(name=n) for n in {v[3] for v in INGREDIENTS.values()}}
    db.add_all(suppliers.values())
    ings = {n: Ingredient(name=n, base_unit=u) for n, (u, *_rest) in INGREDIENTS.items()}
    db.add_all(ings.values())
    cats = {n: MenuCategory(name=n, display_order=i) for i, n in enumerate(CATEGORY_ORDER)}
    db.add_all(cats.values())
    db.flush()
    dishes = {}
    for name, (cat, price, veg, _w, recipe) in DISHES.items():
        dishes[name] = MenuItem(category_id=cats[cat].id, name=name, price=D(price), is_vegetarian=veg,
                                prep_time_minutes=15)
        db.add(dishes[name])
    db.flush()
    for name, (*_x, recipe) in DISHES.items():
        for ing, qty in recipe.items():
            db.add(RecipeIngredient(menu_item_id=dishes[name].id, ingredient_id=ings[ing].id, quantity=D(qty),
                                    unit_code=INGREDIENTS[ing][0]))
    tables = [RestaurantTable(number=n, capacity=2 if n <= 4 else (4 if n <= 10 else 8), qr_token=secrets.token_urlsafe(16))
              for n in range(1, 15)]
    db.add_all(tables)
    db.flush()
    return suppliers, ings, dishes, tables


# --- demand -----------------------------------------------------------------------------------------------

def visits_for(day: date, progress: float) -> list[tuple[float, int, str]]:
    """(local hour, party size, slot) for one day. Fri/Sat busier, slow growth over the period."""
    level = (1.0 + 0.15 * progress) * {4: 1.35, 5: 1.45, 6: 1.15}.get(day.weekday(), 1.0) * rng.uniform(0.85, 1.15)
    out = []
    for slot, start, end, mean, sizes in (
        ("lunch", 11.5, 14.5, 14, [1, 1, 2, 2, 3, 4]),
        ("afternoon", 14.5, 17.5, 6, [1, 1, 2, 2]),
        ("dinner", 18.0, 21.5, 18, [2, 2, 2, 3, 4, 4, 5, 6]),
    ):
        for _ in range(max(0, round(rng.gauss(mean * level, 2)))):
            out.append((rng.uniform(start, end), rng.choice(sizes), slot))
    return sorted(out)


def basket(party: int, slot: str) -> dict[str, int]:
    picks: dict[str, int] = defaultdict(int)
    if slot == "afternoon":
        for _ in range(party):
            picks[rng.choice(["Samosa (2 pcs)", "Aloo Sadeko", "French Fries", "Veg Momo", "Chicken Momo"])] += 1
            picks["Masala Tea" if rng.random() < 0.6 else rng.choice(DRINKS)] += 1
        return dict(picks)
    weights = [DISHES[d][3] for d in MAINS]
    for _ in range(party):
        main = rng.choices(MAINS, weights)[0]
        picks[main] += 1
        drink = False
        for comp, p in COMPANIONS.get(main, []):
            if rng.random() < p:
                picks[comp] += 1
                drink = drink or comp in DRINKS
        if not drink and rng.random() < 0.25:
            picks[rng.choice(DRINKS)] += 1
    if party >= 3 and rng.random() < 0.5:  # groups share a snack
        picks[rng.choice(["Chicken Sekuwa", "Chicken Sekuwa", "Aloo Sadeko", "French Fries"])] += 1
    if slot == "dinner" and rng.random() < 0.12:
        picks[rng.choice(["Juju Dhau", "Gulab Jamun"])] += 1
    return dict(picks)


# --- the simulation ---------------------------------------------------------------------------------------

def restock(db: Session, day: date, planned_use: dict[str, float], ings, suppliers, manager: User, horizon: int):
    """Morning purchase: bring each ingredient up to ~1.3x its use over the next `horizon` days."""
    when = local(day, 8)
    by_supplier = defaultdict(list)
    for name, ing in ings.items():
        unit, cost, shelf, supplier = INGREDIENTS[name]
        target = D(str(round(planned_use.get(name, 0) * 1.3 + (5 if unit == "pcs" else 500))))
        if ing.current_stock >= target:
            continue
        qty = target - ing.current_stock
        if unit == "pcs":
            qty = qty.to_integral_value()
        drift = 1 + 0.08 * (day.toordinal() % 180) / 180  # slow food inflation
        price = (D(cost) * D(str(round(drift * rng.uniform(0.95, 1.05), 4)))).quantize(D("0.0001"))
        by_supplier[supplier].append(PurchaseOrderItem(
            ingredient_id=ing.id, quantity=qty, unit_code=unit, unit_cost=price,
            expiry_date=day + timedelta(days=shelf) if shelf else None))
    with at(db, when):
        for supplier, items in by_supplier.items():
            po = PurchaseOrder(supplier_id=suppliers[supplier].id, status=PurchaseOrderStatus.RECEIVED,
                               order_date=day, received_at=when, created_by_id=manager.id, items=items)
            db.add(po)
            db.flush()
            for it in items:
                ledger.receive(db, db.get(Ingredient, it.ingredient_id), it.quantity, it.unit_cost, user_id=manager.id,
                               expiry=it.expiry_date, po_item_id=it.id, note=f"Purchase order #{po.id}")


def write_off_expired(db: Session, day: date, cook: User):
    expired = db.scalars(select(StockBatch).where(StockBatch.remaining_qty > 0, StockBatch.expiry_date < day)).all()
    with at(db, local(day, 7.5)):
        for b in expired:
            ing = ledger.lock_ingredients(db, [b.ingredient_id])[b.ingredient_id]
            rec = WasteRecord(waste_type=WasteType.INGREDIENT, ingredient_id=ing.id, batch_id=b.id,
                              quantity=b.remaining_qty, unit_code=ing.base_unit, reason=WasteReason.EXPIRED,
                              recorded_by_id=cook.id)
            db.add(rec)
            db.flush()
            rec.cost = ledger.take(db, ing, b.remaining_qty, MovementType.WASTE, user_id=cook.id,
                                   waste_record_id=rec.id, batch_id=b.id, note="Waste: expired")


def food_waste(db: Session, day: date, dishes, cook: User):
    if rng.random() > 0.2:
        return
    dish = dishes[rng.choice(MAINS)]
    reason = rng.choice([WasteReason.OVERCOOKED, WasteReason.DROPPED])
    needs = ledger.needs_for(db, {dish.id: 1}).get(dish.id, {})
    ings = ledger.lock_ingredients(db, needs)
    if ledger.shortages(db, needs, ings):
        return
    with at(db, local(day, rng.uniform(12, 21))):
        rec = WasteRecord(waste_type=WasteType.FOOD, menu_item_id=dish.id, quantity=D(1), reason=reason,
                          recorded_by_id=cook.id)
        db.add(rec)
        db.flush()
        rec.cost = sum((ledger.take(db, ings[i], q, MovementType.WASTE, user_id=cook.id, waste_record_id=rec.id,
                                    note=f"Waste: {dish.name} ({reason.value})") for i, q in needs.items()), D(0))


def serve_visit(db: Session, start: datetime, party: int, picks: dict[str, int], table: RestaurantTable,
                dishes, people) -> str:
    waiter, cook, manager = rng.choice(people["waiter"]), rng.choice(people["kitchen"]), people["admin"][0]
    minutes = lambda m: start + timedelta(minutes=m)  # noqa: E731
    lines = [OrderLineIn(menu_item_id=dishes[d].id, quantity=q) for d, q in picks.items()]
    customer = rng.random() < 0.6
    with at(db, start):
        session = DiningSession(table_id=table.id)
        db.add(session)
        table.status = TableStatus.OCCUPIED
        db.flush()
        try:
            order = orders.create_order(db, session.id, lines, note=None,
                                        source=OrderSource.CUSTOMER if customer else OrderSource.WAITER,
                                        placed_by_id=None if customer else waiter.id)
        except HTTPException:  # stock ran out: the guests leave
            session.status, session.closed_at, table.status = SessionStatus.CLOSED, start, TableStatus.AVAILABLE
            return "short"
    outcome = "paid"
    with at(db, minutes(2)):
        if customer:
            if rng.random() < 0.02:
                orders.transition(db, order, S.REJECTED, role=RoleName.WAITER, actor_id=waiter.id,
                                  note=rng.choice(["Duplicate order", "Table not seated"]))
                outcome = "rejected"
            else:
                order.accepted_by_id = waiter.id
                orders.transition(db, order, S.ACCEPTED, role=RoleName.WAITER, actor_id=waiter.id)
    if outcome == "paid" and rng.random() < 0.01:
        with at(db, minutes(4)):
            orders.transition(db, order, S.CANCELLED, role=RoleName.WAITER, actor_id=waiter.id,
                              note="Guest changed their mind")
        outcome = "cancelled"
    if outcome != "paid":
        session.status, session.closed_at, table.status = SessionStatus.CLOSED, minutes(5), TableStatus.AVAILABLE
        return outcome
    try:
        with at(db, minutes(rng.uniform(5, 12))):
            orders.transition(db, order, S.PREPARING, role=RoleName.KITCHEN, actor_id=cook.id)
    except HTTPException:  # an ingredient ran out between ordering and cooking
        with at(db, minutes(6)):
            orders.transition(db, order, S.CANCELLED, role=RoleName.WAITER, actor_id=waiter.id, note="Out of stock")
        session.status, session.closed_at, table.status = SessionStatus.CLOSED, minutes(8), TableStatus.AVAILABLE
        return "short"
    cooked = rng.uniform(15, 25)
    with at(db, minutes(cooked)):
        orders.transition(db, order, S.READY, role=RoleName.KITCHEN, actor_id=cook.id)
    with at(db, minutes(cooked + 3)):
        orders.transition(db, order, S.SERVED, role=RoleName.WAITER, actor_id=waiter.id)
    stay = 25 + 10 * party + rng.uniform(0, 25)
    with at(db, minutes(stay)):
        bill = billing.generate(db, session, waiter.id)
        if rng.random() < 0.03:
            bill.discount_amount = billing.money(bill.subtotal * D("0.10"))
            bill.discount_reason, bill.discount_by_id = "Regular guest", manager.id
            billing.recalc(bill, bill.subtotal)
    with at(db, minutes(stay + 4)):
        db.add(Payment(bill_id=bill.id, kind=PaymentKind.PAYMENT, amount=bill.total, received_by_id=waiter.id,
                       method=rng.choices(list(PaymentMethod), [5, 2, 3])[0]))
        db.flush()
        db.refresh(bill)
        billing.settle(db, bill, waiter)
    session.closed_at = minutes(stay + 5)
    table.status = TableStatus.AVAILABLE
    return "paid"


def run(days: int) -> None:
    with Session(engine) as db:
        if db.scalar(select(func.count()).select_from(Order)):
            sys.exit("The demo database already has orders. Use --reset to wipe and re-seed it.")
        people = staff(db)
        suppliers, ings, dishes, tables = build_restaurant(db)
        db.commit()

        today = datetime.now(TZ).date()
        first = today - timedelta(days=days)
        plan = {}
        for i in range(days):
            d = first + timedelta(days=i)
            plan[d] = [(h, party, slot, basket(party, slot)) for h, party, slot in visits_for(d, i / days)]
        use = defaultdict(lambda: defaultdict(float))  # day -> ingredient -> planned use
        for d, vs in plan.items():
            for *_x, picks in vs:
                for dish, q in picks.items():
                    for ing, per in DISHES[dish][4].items():
                        use[d][ing] += per * q

        counts = defaultdict(int)
        for i, (d, vs) in enumerate(plan.items()):
            write_off_expired(db, d, people["kitchen"][0])
            if d.weekday() in (0, 2, 4) or i == 0:  # deliveries Mon/Wed/Fri, covering until the next one
                horizon = {0: 2, 2: 2, 4: 3}.get(d.weekday(), 3)
                ahead = defaultdict(float)
                for k in range(horizon):
                    for ing, q in use.get(d + timedelta(days=k), {}).items():
                        ahead[ing] += q
                restock(db, d, ahead, ings, suppliers, people["admin"][0], horizon)
            free_at = {t.id: datetime.min.replace(tzinfo=UTC) for t in tables}
            for hour, party, _slot, picks in vs:
                start = local(d, hour)
                fits = [t for t in tables if t.capacity >= party and free_at[t.id] <= start]
                if not fits:
                    counts["no table"] += 1
                    continue
                table = min(fits, key=lambda t: t.capacity)
                counts[serve_visit(db, start, party, picks, table, dishes, people)] += 1
                free_at[table.id] = start + timedelta(minutes=40 + 10 * party + 25)
            food_waste(db, d, dishes, people["kitchen"][1])
            db.commit()
            if (i + 1) % 30 == 0 or i + 1 == days:
                print(f"  {d}: day {i + 1}/{days}, visits so far {dict(counts)}", flush=True)

        # Orders touched in later steps carry the real clock in updated_at; align it with their history.
        db.execute(text("UPDATE orders o SET updated_at = h.last FROM (SELECT order_id, max(changed_at) AS last "
                        "FROM order_status_history GROUP BY order_id) h WHERE h.order_id = o.id"))
        db.execute(text("UPDATE orders o SET stock_deducted_at = h.changed_at FROM order_status_history h "
                        "WHERE h.order_id = o.id AND h.to_status = 'preparing'"))
        db.execute(text("UPDATE bills SET updated_at = generated_at"))
        db.commit()
        print(f"Done: {dict(counts)}")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--days", type=int, default=180)
    p.add_argument("--reset", action="store_true", help="wipe the demo database first")
    args = p.parse_args()
    print(f"Demo database: {make_url(URL).render_as_string(hide_password=True)}")
    prepare_database(args.reset)
    run(args.days)
    print("Next: create an admin for it:  DATABASE_URL=<demo url> python -m app.create_admin")


if __name__ == "__main__":
    main()
