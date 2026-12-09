"""Market basket analysis: Apriori over completed orders (one basket = the distinct dishes of one order),
and recommendations from the stored rules. Rules are plain rows (association_rules), so there is no fitted
model object to save with joblib here; the forecasting models in 6.3 do save artifacts."""

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core import clock
from app.modules.menu.models import MenuCategory, MenuItem
from app.modules.ml.models import AssociationRule, MLModelRun, RunStatus
from app.modules.ml import runs
from app.modules.ml.runs import train_run
from app.modules.ml.schemas import RecommendationOut
from app.modules.orders.models import Order, OrderItem, OrderStatus

MODEL_TYPE = "basket"
MIN_MULTI_ITEM_BASKETS = 100
PARAMS = {"min_support": 0.02, "min_confidence": 0.3, "min_lift": 1.0, "max_len": 3,
          "min_multi_item_baskets": MIN_MULTI_ITEM_BASKETS}


def train(db: Session) -> MLModelRun:
    import mlxtend  # pandas, scikit-learn and mlxtend take seconds to import: only when training

    return train_run(db, MODEL_TYPE, f"apriori-{mlxtend.__version__}", PARAMS, lambda run: _fit(db, run))


def _fit(db: Session, run: MLModelRun) -> None:
    import pandas as pd
    from mlxtend.frequent_patterns import apriori, association_rules

    rows = db.execute(
        select(OrderItem.order_id, OrderItem.menu_item_id).join(Order, Order.id == OrderItem.order_id)
        .where(Order.status == OrderStatus.COMPLETED)
    ).all()
    span = db.execute(select(func.min(Order.created_at), func.max(Order.created_at))
                      .where(Order.status == OrderStatus.COMPLETED)).one()
    if span[0]:
        run.train_from, run.train_to = span[0].astimezone(clock.TZ).date(), span[1].astimezone(clock.TZ).date()
    baskets = pd.crosstab(pd.Series([r[0] for r in rows], name="order"),
                          pd.Series([r[1] for r in rows], name="dish")).astype(bool)
    multi = int((baskets.sum(axis=1) > 1).sum())
    run.n_samples = len(baskets)
    run.metrics = {"baskets": len(baskets), "multi_item_baskets": multi}
    if multi < MIN_MULTI_ITEM_BASKETS:
        run.status = RunStatus.INSUFFICIENT_DATA
        run.notes = f"Needs at least {MIN_MULTI_ITEM_BASKETS} orders with two or more dishes; found {multi}."
        return

    frequent = apriori(baskets, min_support=PARAMS["min_support"], use_colnames=True, max_len=PARAMS["max_len"])
    rules = association_rules(frequent, num_itemsets=len(baskets), metric="confidence",
                              min_threshold=PARAMS["min_confidence"]) if len(frequent) else pd.DataFrame()
    if len(rules):
        # One recommended dish per rule keeps recommendations simple to show and explain.
        rules = rules[(rules["lift"] > PARAMS["min_lift"]) & (rules["consequents"].map(len) == 1)]
    run.status = RunStatus.SUCCESS
    db.flush()
    run.metrics = {**run.metrics, "frequent_itemsets": len(frequent), "rules": len(rules),
                    "max_lift": round(float(rules["lift"].max()), 3) if len(rules) else None,
                    "mean_lift": round(float(rules["lift"].mean()), 3) if len(rules) else None}
    db.add_all(
        AssociationRule(model_run_id=run.id, antecedents=sorted(int(i) for i in r.antecedents),
                        consequents=sorted(int(i) for i in r.consequents), support=float(r.support),
                        confidence=float(r.confidence), lift=float(r.lift))
        for r in rules.itertuples()
    )


def active_run(db: Session) -> MLModelRun | None:
    return runs.active_run(db, MODEL_TYPE)


def recommend(db: Session, cart: list[int], limit: int = 3) -> list[RecommendationOut]:
    """Dishes that often go with what is in the cart, best first. Empty when there is no trained model."""
    cart_set = set(cart)
    run = active_run(db)
    if run is None or not cart_set:
        return []
    rules = db.scalars(select(AssociationRule).where(
        AssociationRule.model_run_id == run.id, AssociationRule.antecedents.contained_by(sorted(cart_set))))
    best: dict[int, AssociationRule] = {}
    for r in rules:
        item = r.consequents[0]
        if item in cart_set:
            continue
        # A rule explained by more of the cart is more specific; then higher lift, then confidence.
        key = (len(r.antecedents), r.lift, r.confidence)
        if item not in best or key > (len(best[item].antecedents), best[item].lift, best[item].confidence):
            best[item] = r
    if not best:
        return []
    ordered = sorted(best.values(), key=lambda r: (r.lift, r.confidence), reverse=True)
    names = dict(db.execute(select(MenuItem.id, MenuItem.name).where(MenuItem.id.in_(cart_set))).all())
    dishes = {m.id: m for m in db.scalars(
        select(MenuItem).join(MenuCategory, MenuCategory.id == MenuItem.category_id)
        .where(MenuItem.id.in_(best), MenuItem.is_active, MenuItem.is_available, MenuCategory.is_active))}
    out = []
    for r in ordered:
        dish = dishes.get(r.consequents[0])
        if dish is None:  # retired or sold out since training
            continue
        out.append(RecommendationOut(
            menu_item_id=dish.id, name=dish.name, price=dish.price, is_vegetarian=dish.is_vegetarian,
            image_url=dish.image_url, because=[names[i] for i in r.antecedents if i in names],
            confidence=r.confidence, lift=r.lift))
        if len(out) == limit:
            break
    return out
