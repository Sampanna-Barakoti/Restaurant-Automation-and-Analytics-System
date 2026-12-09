import pytest

from app.core.config import settings
from tests.conftest import bearer

API = "/api/v1/menu"
PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64
JPG = b"\xff\xd8\xff\xe0" + b"\x00" * 64


@pytest.fixture
def admin_h(make_user, login):
    return bearer(login(make_user("admin")))


@pytest.fixture
def menu(client, admin_h):
    """Two categories (one later deactivated) with veg / non-veg / unavailable items."""
    def cat(name, order):
        r = client.post(f"{API}/categories", json={"name": name, "display_order": order}, headers=admin_h)
        assert r.status_code == 201, r.text
        return r.json()

    def item(category, name, price, veg, **extra):
        body = {"category_id": category["id"], "name": name, "price": price, "is_vegetarian": veg, **extra}
        r = client.post(f"{API}/items", json=body, headers=admin_h)
        assert r.status_code == 201, r.text
        return r.json()

    mains, drinks = cat("Mains", 1), cat("Drinks", 2)
    return {
        "mains": mains,
        "drinks": drinks,
        "momo": item(mains, "Chicken Momo", "250.00", False, description="Steamed dumplings"),
        "dal": item(mains, "Dal Bhat", "300", True),
        "lassi": item(drinks, "Mango Lassi", "150.50", True, is_available=False),
    }


def names(r):
    assert r.status_code == 200, r.text
    return [i["name"] for i in r.json()]


def test_public_menu_filters(client, menu):
    assert names(client.get(f"{API}/items")) == ["Chicken Momo", "Dal Bhat", "Mango Lassi"]
    assert names(client.get(f"{API}/items?veg=true")) == ["Dal Bhat", "Mango Lassi"]
    assert names(client.get(f"{API}/items?veg=false")) == ["Chicken Momo"]
    assert names(client.get(f"{API}/items?available_only=true")) == ["Chicken Momo", "Dal Bhat"]
    assert names(client.get(f"{API}/items?q=dumpling")) == ["Chicken Momo"]  # searches description
    assert names(client.get(f"{API}/items?q=MOMO")) == ["Chicken Momo"]  # case-insensitive
    assert names(client.get(f"{API}/items?category_id={menu['drinks']['id']}")) == ["Mango Lassi"]


def test_price_is_exact_decimal(client, menu):
    lassi = next(i for i in client.get(f"{API}/items").json() if i["name"] == "Mango Lassi")
    assert lassi["price"] == "150.50"


def test_inactive_items_and_categories_hidden_from_public(client, admin_h, menu):
    client.patch(f"{API}/items/{menu['momo']['id']}", json={"is_active": False}, headers=admin_h)
    client.patch(f"{API}/categories/{menu['drinks']['id']}", json={"is_active": False}, headers=admin_h)
    assert names(client.get(f"{API}/items")) == ["Dal Bhat"]
    assert [c["name"] for c in client.get(f"{API}/categories").json()] == ["Mains"]
    # Admin can still see everything to re-enable it.
    assert len(client.get(f"{API}/items?include_inactive=true", headers=admin_h).json()) == 3
    assert len(client.get(f"{API}/categories?include_inactive=true", headers=admin_h).json()) == 2


@pytest.mark.parametrize("role", [None, "waiter", "kitchen"])
def test_only_admin_lists_inactive(client, make_user, login, menu, role):
    h = bearer(login(make_user(role))) if role else {}
    assert client.get(f"{API}/items?include_inactive=true", headers=h).status_code == 403


def test_invalid_staff_token_on_public_menu_is_rejected(client, menu):
    assert client.get(f"{API}/items", headers={"Authorization": "Bearer junk"}).status_code == 401


@pytest.mark.parametrize("role,expected", [("waiter", 403), ("kitchen", 403)])
def test_only_admin_edits_menu(client, make_user, login, menu, role, expected):
    h = bearer(login(make_user(role)))
    assert client.post(f"{API}/categories", json={"name": "X"}, headers=h).status_code == expected
    r = client.patch(f"{API}/items/{menu['dal']['id']}", json={"price": "1"}, headers=h)
    assert r.status_code == expected


def test_validation_and_conflicts(client, admin_h, menu):
    base = {"category_id": menu["mains"]["id"], "name": "New", "is_vegetarian": True}
    assert client.post(f"{API}/items", json={**base, "price": "-1"}, headers=admin_h).status_code == 422
    assert client.post(f"{API}/items", json={**base, "price": "1.005"}, headers=admin_h).status_code == 422
    assert client.post(f"{API}/items", json={**base, "price": "1", "category_id": 99999}, headers=admin_h).status_code == 400
    dup = {**base, "name": "Dal Bhat", "price": "1"}
    assert client.post(f"{API}/items", json=dup, headers=admin_h).status_code == 409
    assert client.post(f"{API}/categories", json={"name": "Mains"}, headers=admin_h).status_code == 409


@pytest.mark.parametrize("role,expected", [("kitchen", 200), ("admin", 200), ("waiter", 403)])
def test_availability_toggle_roles(client, make_user, login, menu, role, expected):
    h = bearer(login(make_user(role)))
    r = client.patch(f"{API}/items/{menu['momo']['id']}/availability", json={"is_available": False}, headers=h)
    assert r.status_code == expected
    if expected == 200:
        assert r.json()["is_available"] is False


def test_image_upload_validates_and_replaces(client, admin_h, menu, tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "media_dir", str(tmp_path))
    url = f"{API}/items/{menu['dal']['id']}/image"

    r = client.post(url, files={"file": ("evil.png", b"<script>alert(1)</script>", "image/png")}, headers=admin_h)
    assert r.status_code == 415  # content type is checked from bytes, not the claimed type
    big = b"\xff\xd8\xff" + b"\x00" * (2 * 1024 * 1024)
    assert client.post(url, files={"file": ("big.jpg", big, "image/jpeg")}, headers=admin_h).status_code == 413

    first = client.post(url, files={"file": ("a.png", PNG, "image/png")}, headers=admin_h).json()["image_url"]
    assert first.startswith("/media/menu/") and first.endswith(".png")
    first_file = tmp_path / first.removeprefix("/media/")
    assert first_file.read_bytes() == PNG

    second = client.post(url, files={"file": ("../../b.jpg", JPG, "image/jpeg")}, headers=admin_h).json()["image_url"]
    assert second.endswith(".jpg") and ".." not in second
    assert not first_file.exists()  # old image removed


def test_waiter_cannot_upload_image(client, make_user, login, menu):
    h = bearer(login(make_user("waiter")))
    r = client.post(f"{API}/items/{menu['dal']['id']}/image", files={"file": ("a.png", PNG, "image/png")}, headers=h)
    assert r.status_code == 403
