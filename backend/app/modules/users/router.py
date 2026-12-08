from fastapi import APIRouter, HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.core.deps import DB, AdminUser
from app.core.security import hash_password
from app.modules.users.models import Role, User
from app.modules.users.schemas import UserCreate, UserOut, UserUpdate

router = APIRouter(prefix="/users", tags=["users"])


def _role(db: DB, name: str) -> Role:
    return db.scalars(select(Role).where(Role.name == name)).one()


def _get(db: DB, user_id: int) -> User:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "User not found")
    return user


@router.get("", response_model=list[UserOut])
def list_users(db: DB, _: AdminUser, role: str | None = None, active: bool | None = None):
    q = select(User).join(User.role).order_by(User.full_name)
    if role:
        q = q.where(Role.name == role)
    if active is not None:
        q = q.where(User.is_active == active)
    return db.scalars(q).all()


@router.post("", response_model=UserOut, status_code=status.HTTP_201_CREATED)
def create_user(body: UserCreate, db: DB, _: AdminUser):
    user = User(
        full_name=body.full_name,
        email=body.email.lower(),
        phone=body.phone,
        password_hash=hash_password(body.password),
        role=_role(db, body.role),
    )
    db.add(user)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status.HTTP_409_CONFLICT, "A user with this email already exists")
    return user


@router.get("/{user_id}", response_model=UserOut)
def get_user(user_id: int, db: DB, _: AdminUser):
    return _get(db, user_id)


@router.patch("/{user_id}", response_model=UserOut)
def update_user(user_id: int, body: UserUpdate, db: DB, admin: AdminUser):
    """Also handles deactivation (is_active=false). Users are never hard-deleted: orders reference them."""
    user = _get(db, user_id)
    changes = body.model_dump(exclude_unset=True)

    if user.id == admin.id and (changes.get("is_active") is False or changes.get("role", "admin") != "admin"):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "You cannot deactivate or demote your own account")

    revoke_tokens = False
    if "password" in changes:
        user.password_hash = hash_password(changes.pop("password"))
        revoke_tokens = True
    if "role" in changes:
        new_role = changes.pop("role")
        revoke_tokens |= new_role != user.role_name
        user.role = _role(db, new_role)
    if changes.get("is_active") is False:
        revoke_tokens = True
    for field, value in changes.items():
        setattr(user, field, value)
    if revoke_tokens:
        user.token_version += 1

    db.commit()
    return user
