from datetime import timedelta

import pytest

from app.core.clock import today
from app.core.config import settings
from tests.conftest import bearer

API = "/api/v1/offers"
PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64


@pytest.fixture
def admin_h(make_user, login):
    return bearer(login(make_user("admin")))


def make(client, h, **body):
    r = client.post(API, json={"title": "Happy hour", **body}, headers=h)
    assert r.status_code == 201, r.text
    return r.json()


def titles(client, **kw):
    return [o["title"] for o in client.get(API, **kw).json()]


def test_customers_see_only_current_offers(client, admin_h):
    d = today()
    make(client, admin_h, title="Always")
    make(client, admin_h, title="Running", starts_on=str(d - timedelta(days=1)), ends_on=str(d + timedelta(days=1)))
    make(client, admin_h, title="Ended", ends_on=str(d - timedelta(days=1)))
    make(client, admin_h, title="Soon", starts_on=str(d + timedelta(days=1)))
    off = make(client, admin_h, title="Switched off")
    client.patch(f"{API}/{off['id']}", json={"is_active": False}, headers=admin_h)

    assert titles(client) == ["Always", "Running"]  # no login needed
    assert len(titles(client, params={"include_inactive": True}, headers=admin_h)) == 5


def test_inactive_listing_is_admin_only(client, make_user, login):
    assert client.get(API, params={"include_inactive": True}).status_code == 403
    waiter = bearer(login(make_user("waiter")))
    assert client.get(API, params={"include_inactive": True}, headers=waiter).status_code == 403


def test_dates_must_be_in_order(client, admin_h):
    d = today()
    bad = {"title": "Backwards", "starts_on": str(d), "ends_on": str(d - timedelta(days=1))}
    assert client.post(API, json=bad, headers=admin_h).status_code == 422
    off = make(client, admin_h, starts_on=str(d), ends_on=str(d + timedelta(days=2)))
    r = client.patch(f"{API}/{off['id']}", json={"ends_on": str(d - timedelta(days=1))}, headers=admin_h)
    assert r.status_code == 422


def test_image_upload_checks_bytes(client, admin_h, tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "media_dir", str(tmp_path))
    off = make(client, admin_h)
    url = f"{API}/{off['id']}/image"
    assert client.post(url, files={"file": ("x.png", b"<script>", "image/png")}, headers=admin_h).status_code == 415
    ok = client.post(url, files={"file": ("a.png", PNG, "image/png")}, headers=admin_h).json()
    assert ok["image_url"].startswith("/media/offers/") and (tmp_path / ok["image_url"].removeprefix("/media/")).exists()
