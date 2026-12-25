import logging
from pathlib import Path

from fastapi import APIRouter, FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from app.core.config import settings
from app.modules.analytics.router import router as analytics_router
from app.modules.auth.router import router as auth_router
from app.modules.inventory.router import router as inventory_router
from app.modules.menu.router import router as menu_router
from app.modules.ml.router import router as ml_router
from app.modules.offers.router import router as offers_router
from app.modules.orders.customer_router import router as customer_orders_router
from app.modules.orders.router import router as orders_router
from app.modules.realtime.router import router as realtime_router
from app.modules.billing.router import router as billing_router
from app.modules.inventory.stock_router import router as stock_router
from app.modules.suppliers.router import router as purchasing_router
from app.modules.waste.router import router as waste_router
from app.modules.tables.router import public_router as customer_router
from app.modules.tables.router import router as tables_router
from app.modules.users.router import router as users_router

logging.basicConfig(
    level=settings.log_level, format="%(asctime)s %(levelname)s %(name)s: %(message)s"
)

app = FastAPI(
    title="Restaurant Automation API",
    version="1.0.0"
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origin_list,
    allow_origin_regex=settings.cors_origin_regex or None,
    allow_credentials=False,  # bearer tokens in headers, no cookies
    allow_methods=["*"],
    allow_headers=["*"],
)

api = APIRouter(prefix="/api/v1")


@api.get("/meta")
def meta():
    """Public: lets every app show a DEMO DATA banner when the server runs on the demo database."""
    return {"data_source": settings.data_source}


api.include_router(auth_router)
api.include_router(users_router)
api.include_router(tables_router)
api.include_router(menu_router)
api.include_router(offers_router)
api.include_router(inventory_router)
api.include_router(customer_router)
api.include_router(customer_orders_router)
api.include_router(orders_router)
api.include_router(realtime_router)
api.include_router(billing_router)
api.include_router(stock_router)
api.include_router(purchasing_router)
api.include_router(waste_router)
api.include_router(analytics_router)
api.include_router(ml_router)
app.include_router(api)

Path(settings.media_dir).mkdir(exist_ok=True)
app.mount("/media", StaticFiles(directory=settings.media_dir), name="media")


@app.get("/")
def home():
    return {
        "message": "Restaurant Automation API is running"
    }

@app.get("/health")
def health():
    return {
        "status": "healthy"
    }
