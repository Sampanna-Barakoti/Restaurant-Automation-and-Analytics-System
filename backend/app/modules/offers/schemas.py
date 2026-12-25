from datetime import date

from pydantic import BaseModel, ConfigDict, Field, model_validator


class OfferOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    title: str
    description: str | None
    badge: str | None
    image_url: str | None
    starts_on: date | None
    ends_on: date | None
    display_order: int
    is_active: bool


class OfferCreate(BaseModel):
    title: str = Field(min_length=1, max_length=80)
    description: str | None = Field(default=None, max_length=500)
    badge: str | None = Field(default=None, max_length=24)
    starts_on: date | None = None
    ends_on: date | None = None
    display_order: int = Field(default=0, ge=0, le=1000)

    @model_validator(mode="after")
    def _dates(self):
        if self.starts_on and self.ends_on and self.ends_on < self.starts_on:
            raise ValueError("The end date is before the start date")
        return self


class OfferUpdate(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=80)
    description: str | None = Field(default=None, max_length=500)
    badge: str | None = Field(default=None, max_length=24)
    starts_on: date | None = None
    ends_on: date | None = None
    display_order: int | None = Field(default=None, ge=0, le=1000)
    is_active: bool | None = None
