"""Test setup: runs Alembic migrations against a dedicated test database, then gives
each test a transaction that is rolled back afterwards (tests never see each other's data)."""

import os

from dotenv import load_dotenv

load_dotenv()
TEST_DB_URL = os.environ.get("TEST_DATABASE_URL", "")
# Guard: the schema below is dropped and rebuilt, so never point this at a real database.
assert "test" in TEST_DB_URL.rsplit("/", 1)[-1], "TEST_DATABASE_URL must name a database containing 'test'"
os.environ["DATABASE_URL"] = TEST_DB_URL  # must happen before app modules create the engine

import pytest  # noqa: E402
from alembic import command  # noqa: E402
from alembic.config import Config  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import create_engine, make_url, select, text  # noqa: E402
from sqlalchemy.orm import Session  # noqa: E402

import app.core.security as security  # noqa: E402
from app.core.db import engine, get_db  # noqa: E402
from app.core.security import hash_password  # noqa: E402
from app.main import app  # noqa: E402
from app.modules.users.models import Role, User  # noqa: E402


def _ensure_database(url: str) -> None:
    u = make_url(url)
    admin = create_engine(u.set(database="postgres"), isolation_level="AUTOCOMMIT")
    with admin.connect() as c:
        if not c.scalar(text("SELECT 1 FROM pg_database WHERE datname = :n"), {"n": u.database}):
            c.execute(text(f'CREATE DATABASE "{u.database}"'))
    admin.dispose()


# Tests only: cheap argon2 parameters. Production keeps pwdlib's recommended (deliberately slow) settings.
from pwdlib import PasswordHash  # noqa: E402
from pwdlib.hashers.argon2 import Argon2Hasher  # noqa: E402

security._hasher = PasswordHash((Argon2Hasher(time_cost=1, memory_cost=1024, parallelism=1),))


@pytest.fixture(scope="session", autouse=True)
def migrated_db():
    _ensure_database(TEST_DB_URL)
    with engine.begin() as c:
        c.execute(text("DROP SCHEMA public CASCADE; CREATE SCHEMA public"))
    cfg = Config("alembic.ini")
    cfg.set_main_option("sqlalchemy.url", TEST_DB_URL.replace("%", "%%"))
    command.upgrade(cfg, "head")
    yield


@pytest.fixture
def db():
    conn = engine.connect()
    outer = conn.begin()
    session = Session(bind=conn, join_transaction_mode="create_savepoint", expire_on_commit=False)
    yield session
    session.close()
    outer.rollback()
    conn.close()


@pytest.fixture
def client(db):
    def _db():  # a generator, like the real get_db
        yield db

    app.dependency_overrides[get_db] = _db
    yield TestClient(app)
    app.dependency_overrides.clear()


PASSWORD = "correct-horse-1"


@pytest.fixture
def make_user(db):
    def _make(role: str, email: str | None = None, active: bool = True) -> User:
        user = User(
            full_name=f"Test {role}",
            email=email or f"{role}-{os.urandom(4).hex()}@example.com",
            password_hash=hash_password(PASSWORD),
            role=db.scalars(select(Role).where(Role.name == role)).one(),
            is_active=active,
        )
        db.add(user)
        db.commit()
        return user

    return _make


@pytest.fixture
def login(client):
    def _login(user: User, password: str = PASSWORD) -> dict:
        r = client.post("/api/v1/auth/login", data={"username": user.email, "password": password})
        assert r.status_code == 200, r.text
        return r.json()

    return _login


def bearer(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['access_token']}"}
