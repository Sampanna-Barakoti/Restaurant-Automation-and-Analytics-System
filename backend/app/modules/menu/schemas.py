from decimal import Decimal

from pydantic import BaseModel, ConfigDict, Field

from app.core.types import MoneyOut


class CategoryOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    description: str | None
    display_order: int
    is_active: bool


class CategoryCreate(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    description: str | None = Field(default=None, max_length=500)
    display_order: int = Field(default=0, ge=0, le=1000)


class CategoryUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=80)
    description: str | None = Field(default=None, max_length=500)
    display_order: int | None = Field(default=None, ge=0, le=1000)
    is_active: bool | None = None


class MenuItemOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    category_id: int
    name: str
    description: str | None
    price: MoneyOut
    is_vegetarian: bool
    is_available: bool
    is_active: bool
    image_url: str | None  # path under the API host, e.g. /media/menu/12-ab12.jpg
    prep_time_minutes: int | None


class MenuItemCreate(BaseModel):
    category_id: int
    name: str = Field(min_length=1, max_length=120)
    description: str | None = Field(default=None, max_length=1000)
    price: Decimal = Field(ge=0, max_digits=10, decimal_places=2)
    is_vegetarian: bool
    is_available: bool = True
    prep_time_minutes: int | None = Field(default=None, gt=0, le=240)


class MenuItemUpdate(BaseModel):
    category_id: int | None = None
    name: str | None = Field(default=None, min_length=1, max_length=120)
    description: str | None = Field(default=None, max_length=1000)
    price: Decimal | None = Field(default=None, ge=0, max_digits=10, decimal_places=2)
    is_vegetarian: bool | None = None
    is_available: bool | None = None
    is_active: bool | None = None
    prep_time_minutes: int | None = Field(default=None, gt=0, le=240)


class AvailabilityUpdate(BaseModel):
    is_available: bool
