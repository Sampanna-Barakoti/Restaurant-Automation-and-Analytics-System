import logging
import secrets
from pathlib import Path

from fastapi import APIRouter, HTTPException, UploadFile, status
from sqlalchemy import select

from app.core.clock import today
from app.core.config import settings
from app.core.deps import DB, AdminUser, OptionalStaff
from app.modules.menu.router import MAX_IMAGE_BYTES, _image_ext
from app.modules.offers.models import Offer
from app.modules.offers.schemas import OfferCreate, OfferOut, OfferUpdate
from app.modules.users.models import RoleName

router = APIRouter(prefix="/offers", tags=["offers"])
log = logging.getLogger(__name__)


def _get(db: DB, offer_id: int) -> Offer:
    offer = db.get(Offer, offer_id)
    if offer is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Offer not found")
    return offer


def _check_dates(offer: Offer) -> None:
    if offer.starts_on and offer.ends_on and offer.ends_on < offer.starts_on:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "The end date is before the start date")


@router.get("", response_model=list[OfferOut])
def list_offers(db: DB, user: OptionalStaff, include_inactive: bool = False):
    """Customers see only offers that are active and inside their dates; admins can list them all."""
    if include_inactive and (user is None or user.role_name != RoleName.ADMIN):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Only admins can list inactive offers")
    offers = db.scalars(select(Offer).order_by(Offer.display_order, Offer.id)).all()
    return offers if include_inactive else [o for o in offers if o.is_current(today())]


@router.post("", response_model=OfferOut, status_code=status.HTTP_201_CREATED)
def create_offer(body: OfferCreate, db: DB, _: AdminUser):
    offer = Offer(**body.model_dump())
    db.add(offer)
    db.commit()
    return offer


@router.patch("/{offer_id}", response_model=OfferOut)
def update_offer(offer_id: int, body: OfferUpdate, db: DB, _: AdminUser):
    offer = _get(db, offer_id)
    for field, value in body.model_dump(exclude_unset=True).items():
        setattr(offer, field, value)
    _check_dates(offer)
    db.commit()
    return offer


@router.post("/{offer_id}/image", response_model=OfferOut)
async def upload_offer_image(offer_id: int, file: UploadFile, db: DB, _: AdminUser):
    offer = _get(db, offer_id)
    data = await file.read(MAX_IMAGE_BYTES + 1)
    if len(data) > MAX_IMAGE_BYTES:
        raise HTTPException(status.HTTP_413_CONTENT_TOO_LARGE, "Image must be 2 MB or smaller")
    ext = _image_ext(data[:12])
    if ext is None:
        raise HTTPException(status.HTTP_415_UNSUPPORTED_MEDIA_TYPE, "Upload a JPEG, PNG or WebP image")
    (Path(settings.media_dir) / "offers").mkdir(parents=True, exist_ok=True)
    relative = f"offers/{offer.id}-{secrets.token_hex(8)}.{ext}"
    (Path(settings.media_dir) / relative).write_bytes(data)
    old, offer.image_path = offer.image_path, relative
    db.commit()
    if old:
        try:
            (Path(settings.media_dir) / old).unlink(missing_ok=True)
        except OSError:
            log.warning("Could not delete old offer image %s", old)
    return offer
