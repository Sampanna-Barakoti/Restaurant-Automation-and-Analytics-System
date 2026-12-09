from app.core.config import Settings


def test_data_source_follows_the_database_name():
    def source(db):
        return Settings(database_url=f"postgresql+psycopg://u:p@localhost:5432/{db}", secret_key="x").data_source

    assert source("restaurant_demo") == "demo"
    assert source("restaurant") == "real"
    assert source("restaurant_test") == "real"
    assert source("demo_restaurant") == "real"  # only the suffix counts


def test_meta_is_public(client):
    r = client.get("/api/v1/meta")
    assert r.status_code == 200 and r.json() == {"data_source": "real"}
