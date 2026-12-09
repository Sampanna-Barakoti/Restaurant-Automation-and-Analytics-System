import logging
import secrets
from pathlib import Path

from fastapi import APIRouter, HTTPException, UploadFile, status
from sqlalchemy import or_, select
from sqlalchemy.exc import IntegrityError

from app.core.config import settings
from app.core.deps import DB, AdminUser, KitchenOrAdmin, OptionalStaff
from app.modules.menu.models import MenuCategory, MenuItem
from app.modules.menu.schemas import (
    AvailabilityUpdate,
    CategoryCreate,
    CategoryOut,
    CategoryUpdate,
    MenuItemCreate,
    MenuItemOut,
    MenuItemUpdate,
)
from app.modules.users.models import RoleName

router = APIRouter(prefix="/menu", tags=["menu"])
log = logging.getLogger(__name__)

MAX_IMAGE_BYTES = 2 * 1024 * 1024
# Detect the real type from the file's first bytes; the client-sent name/content-type is not trusted.
_IMAGE_SIGNATURES = {b"\xff\xd8\xff": "jpg", b"\x89PNG\r\n\x1a\n": "png"}


def _image_ext(head: bytes) -> str | None:
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
        return "webp"
    return next((ext for sig, ext in _IMAGE_SIGNATURES.items() if head.startswith(sig)), None)


def _wants_inactive(include_inactive: bool, user) -> bool:
    if include_inactive and (user is None or user.role_name != RoleName.ADMIN):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Only admins can list inactive menu entries")
    return include_inactive


def _get_item(db: DB, item_id: int) -> MenuItem:
    item = db.get(MenuItem, item_id)
    if item is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Menu item not found")
    return item


def _commit_unique(db: DB, what: str) -> None:
    try:
        db.commit()
    except IntegrityError as e:
        db.rollback()
        if "foreign key" in str(e.orig).lower():
            raise HTTPException(status.HTTP_400_BAD_REQUEST, "Category does not exist")
        raise HTTPException(status.HTTP_409_CONFLICT, f"A {what} with this name already exists")


# --- categories ------------------------------------------------------------------

@router.get("/categories", response_model=list[CategoryOut])
def list_categories(db: DB, user: OptionalStaff, include_inactive: bool = False):
    q = select(MenuCategory).order_by(MenuCategory.display_order, MenuCategory.name)
    if not _wants_inactive(include_inactive, user):
        q = q.where(MenuCategory.is_active)
    return db.scalars(q).all()


@router.post("/categories", response_model=CategoryOut, status_code=status.HTTP_201_CREATED)
def create_category(body: CategoryCreate, db: DB, _: AdminUser):
    category = MenuCategory(**body.model_dump())
    db.add(category)
    _commit_unique(db, "category")
    return category


@router.patch("/categories/{category_id}", response_model=CategoryOut)
def update_category(category_id: int, body: CategoryUpdate, db: DB, _: AdminUser):
    category = db.get(MenuCategory, category_id)
    if category is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Category not found")
    for field, value in body.model_dump(exclude_unset=True).items():
        setattr(category, field, value)
    _commit_unique(db, "category")
    return category


# --- items -----------------------------------------------------------------------

@router.get("/items", response_model=list[MenuItemOut])
def list_items(
    db: DB,
    user: OptionalStaff,
    q: str | None = None,
    category_id: int | None = None,
    veg: bool | None = None,
    available_only: bool = False,
    include_inactive: bool = False,
):
    """Public menu. Hides inactive items and items in inactive categories unless an admin asks."""
    query = (
        select(MenuItem)
        .join(MenuCategory, MenuCategory.id == MenuItem.category_id)
        .order_by(MenuCategory.display_order, MenuCategory.name, MenuItem.name)
    )
    if not _wants_inactive(include_inactive, user):
        query = query.where(MenuItem.is_active, MenuCategory.is_active)
    if q and q.strip():
        term = f"%{q.strip()}%"
        query = query.where(or_(MenuItem.name.ilike(term), MenuItem.description.ilike(term)))
    if category_id is not None:
        query = query.where(MenuItem.category_id == category_id)
    if veg is not None:
        query = query.where(MenuItem.is_vegetarian == veg)
    if available_only:
        query = query.where(MenuItem.is_available)
    return db.scalars(query).all()


@router.post("/items", response_model=MenuItemOut, status_code=status.HTTP_201_CREATED)
def create_item(body: MenuItemCreate, db: DB, _: AdminUser):
    item = MenuItem(**body.model_dump())
    db.add(item)
    _commit_unique(db, "menu item")
    return item


@router.patch("/items/{item_id}", response_model=MenuItemOut)
def update_item(item_id: int, body: MenuItemUpdate, db: DB, _: AdminUser):
    item = _get_item(db, item_id)
    for field, value in body.model_dump(exclude_unset=True).items():
        setattr(item, field, value)
    _commit_unique(db, "menu item")
    return item


@router.patch("/items/{item_id}/availability", response_model=MenuItemOut)
def set_availability(item_id: int, body: AvailabilityUpdate, db: DB, _: KitchenOrAdmin):
    """Kitchen marks a dish sold out / back on without needing full menu-edit rights."""
    item = _get_item(db, item_id)
    item.is_available = body.is_available
    db.commit()
    return item


@router.post("/items/{item_id}/image", response_model=MenuItemOut)
async def upload_image(item_id: int, file: UploadFile, db: DB, _: AdminUser):
    item = _get_item(db, item_id)
    data = await file.read(MAX_IMAGE_BYTES + 1)
    if len(data) > MAX_IMAGE_BYTES:
        raise HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "Image must be 2 MB or smaller")
    ext = _image_ext(data[:12])
    if ext is None:
        raise HTTPException(status.HTTP_415_UNSUPPORTED_MEDIA_TYPE, "Upload a JPEG, PNG or WebP image")

    folder = Path(settings.media_dir) / "menu"
    folder.mkdir(parents=True, exist_ok=True)
    relative = f"menu/{item.id}-{secrets.token_hex(8)}.{ext}"  # random name: no user-controlled paths
    (Path(settings.media_dir) / relative).write_bytes(data)

    old = item.image_path
    item.image_path = relative
    db.commit()
    if old:
        try:
            (Path(settings.media_dir) / old).unlink(missing_ok=True)
        except OSError:
            log.warning("Could not delete old menu image %s", old)
    return item
