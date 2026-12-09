from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

from app.modules.tables.models import SessionStatus, TableStatus


class TableOut(BaseModel):
    id: int
    number: int
    capacity: int
    status: TableStatus
    is_active: bool
    assigned_waiter_id: int | None
    assigned_waiter_name: str | None
    open_session_id: int | None
    qr_url: str


class TableCreate(BaseModel):
    number: int = Field(gt=0, le=9999)
    capacity: int = Field(default=4, gt=0, le=50)
    assigned_waiter_id: int | None = None


class TableUpdate(BaseModel):
    number: int | None = Field(default=None, gt=0, le=9999)
    capacity: int | None = Field(default=None, gt=0, le=50)
    assigned_waiter_id: int | None = None
    is_active: bool | None = None


class TableStatusUpdate(BaseModel):
    # "occupied" is not settable by hand: it follows from opening a visit.
    status: Literal["available", "reserved", "cleaning", "out_of_service"]


class SessionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    table_id: int
    status: SessionStatus
    opened_at: datetime
    closed_at: datetime | None


class CustomerVisitOut(SessionOut):
    table_number: int


class CustomerSessionOut(BaseModel):
    access_token: str
    token_type: str = "bearer"
    session_id: int
    table_id: int
    table_number: int
