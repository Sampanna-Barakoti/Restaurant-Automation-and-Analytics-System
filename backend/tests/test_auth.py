import pytest
from sqlalchemy import select, text
from sqlalchemy.exc import IntegrityError

from app.modules.inventory.models import Unit
from app.modules.tables.models import DiningSession, RestaurantTable
from tests.conftest import PASSWORD, bearer

API = "/api/v1"


# --- authentication ---------------------------------------------------------

def test_login_returns_tokens_and_role(make_user, login):
    tokens = login(make_user("waiter"))
    assert tokens["role"] == "waiter"
    assert tokens["access_token"] and tokens["refresh_token"]


@pytest.mark.parametrize("email,password", [("nobody@example.com", PASSWORD), (None, "wrong-password")])
def test_login_rejects_bad_credentials(client, make_user, email, password):
    user = make_user("waiter")
    r = client.post(f"{API}/auth/login", data={"username": email or user.email, "password": password})
    assert r.status_code == 401


def test_login_is_case_insensitive_on_email(client, make_user):
    user = make_user("kitchen")
    r = client.post(f"{API}/auth/login", data={"username": user.email.upper(), "password": PASSWORD})
    assert r.status_code == 200


def test_inactive_user_cannot_login(client, make_user):
    user = make_user("waiter", active=False)
    r = client.post(f"{API}/auth/login", data={"username": user.email, "password": PASSWORD})
    assert r.status_code == 401


def test_me_requires_valid_token(client, make_user, login):
    assert client.get(f"{API}/auth/me").status_code == 401
    assert client.get(f"{API}/auth/me", headers={"Authorization": "Bearer garbage"}).status_code == 401
    user = make_user("kitchen")
    r = client.get(f"{API}/auth/me", headers=bearer(login(user)))
    assert r.status_code == 200 and r.json()["role"] == "kitchen"


def test_refresh_issues_new_tokens_but_rejects_access_token(client, make_user, login):
    tokens = login(make_user("waiter"))
    r = client.post(f"{API}/auth/refresh", json={"refresh_token": tokens["refresh_token"]})
    assert r.status_code == 200
    r = client.post(f"{API}/auth/refresh", json={"refresh_token": tokens["access_token"]})
    assert r.status_code == 401


def test_refresh_token_cannot_be_used_as_access_token(client, make_user, login):
    tokens = login(make_user("admin"))
    r = client.get(f"{API}/auth/me", headers={"Authorization": f"Bearer {tokens['refresh_token']}"})
    assert r.status_code == 401


# --- authorization ----------------------------------------------------------

@pytest.mark.parametrize("role,expected", [("admin", 200), ("waiter", 403), ("kitchen", 403)])
def test_user_management_is_admin_only(client, make_user, login, role, expected):
    r = client.get(f"{API}/users", headers=bearer(login(make_user(role))))
    assert r.status_code == expected


def test_admin_creates_user_and_duplicate_email_conflicts(client, make_user, login):
    h = bearer(login(make_user("admin")))
    body = {"full_name": "Sita Waiter", "email": "Sita@Example.com", "password": "secret-pass", "role": "waiter"}
    r = client.post(f"{API}/users", json=body, headers=h)
    assert r.status_code == 201 and r.json()["email"] == "sita@example.com" and r.json()["role"] == "waiter"
    assert "password" not in r.text and "hash" not in r.text
    assert client.post(f"{API}/users", json=body, headers=h).status_code == 409


@pytest.mark.parametrize("bad", [{"role": "customer"}, {"password": "short"}, {"email": "not-an-email"}])
def test_create_user_validation(client, make_user, login, bad):
    h = bearer(login(make_user("admin")))
    body = {"full_name": "X Y", "email": "x@example.com", "password": "long-enough", "role": "waiter", **bad}
    assert client.post(f"{API}/users", json=body, headers=h).status_code == 422


def test_deactivation_revokes_existing_tokens_immediately(client, make_user, login):
    admin_h = bearer(login(make_user("admin")))
    waiter = make_user("waiter")
    waiter_tokens = login(waiter)
    assert client.get(f"{API}/auth/me", headers=bearer(waiter_tokens)).status_code == 200

    r = client.patch(f"{API}/users/{waiter.id}", json={"is_active": False}, headers=admin_h)
    assert r.status_code == 200 and r.json()["is_active"] is False

    assert client.get(f"{API}/auth/me", headers=bearer(waiter_tokens)).status_code == 401
    r = client.post(f"{API}/auth/refresh", json={"refresh_token": waiter_tokens["refresh_token"]})
    assert r.status_code == 401


def test_role_change_revokes_tokens(client, make_user, login):
    admin_h = bearer(login(make_user("admin")))
    user = make_user("waiter")
    old = login(user)
    client.patch(f"{API}/users/{user.id}", json={"role": "kitchen"}, headers=admin_h)
    assert client.get(f"{API}/auth/me", headers=bearer(old)).status_code == 401
    assert login(user)["role"] == "kitchen"


def test_admin_cannot_lock_themselves_out(client, make_user, login):
    admin = make_user("admin")
    h = bearer(login(admin))
    assert client.patch(f"{API}/users/{admin.id}", json={"is_active": False}, headers=h).status_code == 400
    assert client.patch(f"{API}/users/{admin.id}", json={"role": "waiter"}, headers=h).status_code == 400
    assert client.patch(f"{API}/users/{admin.id}", json={"full_name": "New Name"}, headers=h).status_code == 200


# --- schema sanity (migration produced the intended constraints / seed data) ---

def test_reference_data_seeded(db):
    assert {u.code for u in db.scalars(select(Unit))} >= {"g", "kg", "ml", "l", "pcs"}


def test_only_one_open_session_per_table(db):
    table = RestaurantTable(number=99, qr_token="tok-99")
    db.add(table)
    db.flush()
    db.add(DiningSession(table_id=table.id))
    db.flush()
    db.add(DiningSession(table_id=table.id))
    with pytest.raises(IntegrityError):
        db.flush()


def test_database_rejects_unknown_enum_value(db):
    table = RestaurantTable(number=98, qr_token="tok-98")
    db.add(table)
    db.flush()
    with pytest.raises(IntegrityError):
        db.execute(text("UPDATE restaurant_tables SET status = 'on_fire' WHERE id = :i"), {"i": table.id})
