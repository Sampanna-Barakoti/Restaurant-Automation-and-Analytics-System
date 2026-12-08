"""Create the first admin account. Usage (from backend/):  python -m app.create_admin

Prompts for the password so it never lands in shell history or source code.
"""

import getpass
import sys

from sqlalchemy import select

from app.core.db import SessionLocal
from app.core.security import hash_password
from app.modules.users.models import Role, RoleName, User


def main() -> None:
    email = input("Admin email: ").strip().lower()
    full_name = input("Full name: ").strip()
    password = getpass.getpass("Password (min 8 chars): ")
    if len(password) < 8 or password != getpass.getpass("Repeat password: "):
        sys.exit("Passwords must match and be at least 8 characters.")

    with SessionLocal() as db:
        if db.scalars(select(User).where(User.email == email)).first():
            sys.exit(f"A user with email {email} already exists.")
        role = db.scalars(select(Role).where(Role.name == RoleName.ADMIN)).one()
        db.add(User(full_name=full_name, email=email, password_hash=hash_password(password), role=role))
        db.commit()
    print(f"Admin {email} created.")


if __name__ == "__main__":
    main()
