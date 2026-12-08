from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.security import OAuth2PasswordRequestForm
from pydantic import BaseModel
from sqlalchemy import select

from app.core.deps import DB, CurrentUser, load_user_from_token
from app.core.security import create_user_tokens, hash_password, verify_password
from app.modules.users.models import User
from app.modules.users.schemas import UserOut

router = APIRouter(prefix="/auth", tags=["auth"])

# Verified against when the email is unknown, so response time doesn't reveal which emails exist.
_DUMMY_HASH = hash_password("timing-equalizer")


class TokenOut(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str
    role: str


class RefreshIn(BaseModel):
    refresh_token: str


@router.post("/login", response_model=TokenOut)
def login(form: Annotated[OAuth2PasswordRequestForm, Depends()], db: DB):
    """`username` is the user's email (OAuth2 form field name)."""
    user = db.scalars(select(User).where(User.email == form.username.strip().lower())).first()
    password_ok = verify_password(form.password, user.password_hash if user else _DUMMY_HASH)
    if not user or not password_ok or not user.is_active:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Incorrect email or password")
    return create_user_tokens(user.id, user.role_name, user.token_version)


@router.post("/refresh", response_model=TokenOut)
def refresh(body: RefreshIn, db: DB):
    user = load_user_from_token(db, body.refresh_token, "refresh")
    return create_user_tokens(user.id, user.role_name, user.token_version)


@router.get("/me", response_model=UserOut)
def me(user: CurrentUser):
    return user
