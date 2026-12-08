from typing import Annotated

import jwt
from fastapi import Depends, HTTPException, status
from fastapi.security import OAuth2PasswordBearer
from sqlalchemy.orm import Session

from app.core.db import get_db
from app.core.security import decode_token
from app.modules.users.models import RoleName, User

DB = Annotated[Session, Depends(get_db)]

oauth2_scheme = OAuth2PasswordBearer(tokenUrl="/api/v1/auth/login")

_unauthorized = HTTPException(
    status.HTTP_401_UNAUTHORIZED, "Invalid or expired credentials", headers={"WWW-Authenticate": "Bearer"}
)


def load_user_from_token(db: Session, token: str, expected_type: str) -> User:
    """Token must be valid AND the user still active with the same token_version,
    so deactivation / password change take effect immediately, not at token expiry."""
    try:
        payload = decode_token(token)
    except jwt.PyJWTError:
        raise _unauthorized
    if payload.get("type") != expected_type or not str(payload.get("sub", "")).isdigit():
        raise _unauthorized
    user = db.get(User, int(payload["sub"]))
    if user is None or not user.is_active or user.token_version != payload.get("ver"):
        raise _unauthorized
    return user


def get_current_user(db: DB, token: Annotated[str, Depends(oauth2_scheme)]) -> User:
    return load_user_from_token(db, token, "access")


CurrentUser = Annotated[User, Depends(get_current_user)]


def require_roles(*roles: RoleName):
    allowed = {r.value for r in roles}

    def guard(user: CurrentUser) -> User:
        if user.role_name not in allowed:
            raise HTTPException(status.HTTP_403_FORBIDDEN, "You do not have permission for this action")
        return user

    return guard


AdminUser = Annotated[User, Depends(require_roles(RoleName.ADMIN))]
