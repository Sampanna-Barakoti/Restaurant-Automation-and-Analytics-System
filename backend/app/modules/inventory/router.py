from decimal import ROUND_HALF_UP, Decimal

from fastapi import APIRouter, HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.core.deps import DB, AdminUser, CurrentUser, KitchenOrAdmin
from app.modules.inventory.models import Ingredient, Unit
from app.modules.inventory.schemas import (
    IngredientCreate,
    IngredientOut,
    IngredientUpdate,
    RecipeIn,
    RecipeLineOut,
    RecipeOut,
    UnitOut,
)
from app.modules.inventory.service import is_low_stock, latest_unit_costs, to_base, units_by_code
from app.modules.menu.models import MenuItem, RecipeIngredient

router = APIRouter(tags=["inventory"])

MONEY = Decimal("0.01")


def _ingredient_out(ing: Ingredient, cost: Decimal | None) -> IngredientOut:
    return IngredientOut(
        id=ing.id,
        name=ing.name,
        base_unit=ing.base_unit,
        current_stock=ing.current_stock,
        min_stock_level=ing.min_stock_level,
        is_active=ing.is_active,
        is_low_stock=is_low_stock(ing),
        latest_unit_cost=cost,
    )


def _get_ingredient(db: DB, ingredient_id: int) -> Ingredient:
    ing = db.get(Ingredient, ingredient_id)
    if ing is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Ingredient not found")
    return ing


def _commit(db: DB) -> None:
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status.HTTP_409_CONFLICT, "An ingredient with this name already exists")


# --- units ---------------------------------------------------------------------------

@router.get("/units", response_model=list[UnitOut])
def list_units(db: DB, _: CurrentUser):
    return db.scalars(select(Unit).order_by(Unit.dimension, Unit.factor_to_base)).all()


# --- ingredients ---------------------------------------------------------------------

@router.get("/inventory/ingredients", response_model=list[IngredientOut])
def list_ingredients(db: DB, _: KitchenOrAdmin, include_inactive: bool = False, low_stock_only: bool = False):
    q = select(Ingredient).order_by(Ingredient.name)
    if not include_inactive:
        q = q.where(Ingredient.is_active)
    ingredients = db.scalars(q).all()
    costs = latest_unit_costs(db)
    out = [_ingredient_out(i, costs.get(i.id)) for i in ingredients]
    return [i for i in out if i.is_low_stock] if low_stock_only else out


@router.post("/inventory/ingredients", response_model=IngredientOut, status_code=status.HTTP_201_CREATED)
def create_ingredient(body: IngredientCreate, db: DB, _: AdminUser):
    unit = db.get(Unit, body.base_unit)
    if unit is None or unit.factor_to_base != 1:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Base unit must be one of: g, ml, pcs")
    ing = Ingredient(name=body.name.strip(), base_unit=unit.code, min_stock_level=body.min_stock_level)
    db.add(ing)
    _commit(db)
    return _ingredient_out(ing, None)


@router.patch("/inventory/ingredients/{ingredient_id}", response_model=IngredientOut)
def update_ingredient(ingredient_id: int, body: IngredientUpdate, db: DB, _: AdminUser):
    ing = _get_ingredient(db, ingredient_id)
    for field, value in body.model_dump(exclude_unset=True).items():
        setattr(ing, field, value.strip() if field == "name" else value)
    _commit(db)
    return _ingredient_out(ing, latest_unit_costs(db, [ing.id]).get(ing.id))


# --- recipes -------------------------------------------------------------------------

def _recipe_out(db: DB, item: MenuItem) -> RecipeOut:
    lines = db.execute(
        select(RecipeIngredient, Ingredient)
        .join(Ingredient, Ingredient.id == RecipeIngredient.ingredient_id)
        .where(RecipeIngredient.menu_item_id == item.id)
        .order_by(Ingredient.name)
    ).all()
    units = units_by_code(db)
    costs = latest_unit_costs(db, [ing.id for _, ing in lines])

    out_lines, total, complete = [], Decimal(0), True
    for line, ing in lines:
        base_qty = to_base(line.quantity, units[line.unit_code], units[ing.base_unit])
        cost = costs.get(ing.id)
        line_cost = (base_qty * cost).quantize(MONEY, ROUND_HALF_UP) if cost is not None else None
        complete &= line_cost is not None
        total += line_cost or 0
        out_lines.append(RecipeLineOut(
            ingredient_id=ing.id,
            ingredient_name=ing.name,
            quantity=line.quantity,
            unit_code=line.unit_code,
            base_quantity=base_qty,
            base_unit=ing.base_unit,
            estimated_cost=line_cost,
        ))

    cost = total if complete and out_lines else None
    profit = item.price - cost if cost is not None else None
    margin = (profit / item.price * 100).quantize(MONEY, ROUND_HALF_UP) if profit is not None and item.price else None
    return RecipeOut(
        menu_item_id=item.id,
        menu_item_name=item.name,
        price=item.price,
        lines=out_lines,
        estimated_cost=cost,
        estimated_gross_profit=profit,
        estimated_margin_percent=margin,
    )


def _get_item(db: DB, item_id: int) -> MenuItem:
    item = db.get(MenuItem, item_id)
    if item is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Menu item not found")
    return item


@router.get("/menu/items/{item_id}/recipe", response_model=RecipeOut, tags=["menu"])
def get_recipe(item_id: int, db: DB, _: KitchenOrAdmin):
    return _recipe_out(db, _get_item(db, item_id))


@router.put("/menu/items/{item_id}/recipe", response_model=RecipeOut, tags=["menu"])
def replace_recipe(item_id: int, body: RecipeIn, db: DB, _: AdminUser):
    """Replaces the whole recipe in one transaction. Past orders are unaffected: their stock
    movements already record the quantities and costs actually used."""
    item = _get_item(db, item_id)
    ids = [line.ingredient_id for line in body.lines]
    if len(ids) != len(set(ids)):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Each ingredient may appear only once in a recipe")

    units = units_by_code(db)
    ingredients = {i.id: i for i in db.scalars(select(Ingredient).where(Ingredient.id.in_(ids)))}
    for line in body.lines:
        ing = ingredients.get(line.ingredient_id)
        if ing is None or not ing.is_active:
            raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Ingredient {line.ingredient_id} does not exist or is inactive")
        unit = units.get(line.unit_code)
        if unit is None:
            raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Unknown unit '{line.unit_code}'")
        to_base(line.quantity, unit, units[ing.base_unit])  # validates dimension

    # Delete old lines first (flush) so re-adding the same ingredient doesn't collide on the primary key.
    item.recipe.clear()
    db.flush()
    item.recipe.extend(
        RecipeIngredient(ingredient_id=line.ingredient_id, quantity=line.quantity, unit_code=line.unit_code)
        for line in body.lines
    )
    db.commit()
    return _recipe_out(db, item)
