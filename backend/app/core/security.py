from datetime import UTC, datetime, timedelta

import jwt
from pwdlib import PasswordHash

from app.core.config import settings

ALGORITHM = "HS256"
_hasher = PasswordHash.recommended()  # argon2id


def hash_password(password: str) -> str:
    return _hasher.hash(password)


def verify_password(password: str, password_hash: str) -> bool:
    return _hasher.verify(password, password_hash)


def create_token(subject: str, token_type: str, expires: timedelta, **claims) -> str:
    now = datetime.now(UTC)
    payload = {"sub": subject, "type": token_type, "iat": now, "exp": now + expires, **claims}
    return jwt.encode(payload, settings.secret_key, algorithm=ALGORITHM)


def decode_token(token: str) -> dict:
    """Raises jwt.PyJWTError on bad signature / expiry."""
    return jwt.decode(token, settings.secret_key, algorithms=[ALGORITHM])


def create_user_tokens(user_id: int, role: str, token_version: int) -> dict:
    claims = {"role": role, "ver": token_version}
    return {
        "access_token": create_token(
            str(user_id), "access", timedelta(minutes=settings.access_token_minutes), **claims
        ),
        "refresh_token": create_token(
            str(user_id), "refresh", timedelta(days=settings.refresh_token_days), **claims
        ),
        "token_type": "bearer",
        "role": role,
    }


def create_customer_token(session_id: int, table_id: int) -> str:
    """Anonymous token scoped to one dining session (table visit). No refresh: rescanning the QR
    issues a new one while the visit is still open."""
    return create_token(
        f"session:{session_id}",
        "access",
        timedelta(hours=settings.customer_session_hours),
        role="customer",
        sid=session_id,
        tid=table_id,
    )
