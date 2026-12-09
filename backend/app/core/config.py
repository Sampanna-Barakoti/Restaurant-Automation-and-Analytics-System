from sqlalchemy import make_url
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str
    secret_key: str
    access_token_minutes: int = 30
    refresh_token_days: int = 7
    customer_session_hours: int = 6

    # Comma-separated exact origins, plus a regex for local dev ports (Flutter web picks random ports).
    cors_origins: str = ""
    cors_origin_regex: str = r"https?://(localhost|127\.0\.0\.1)(:\d+)?"

    # Where the customer web app is served; table QR codes point to <this>/#/t/<qr_token>.
    customer_app_url: str = "http://localhost:5000"

    media_dir: str = "media"
    ml_dir: str = "ml_artifacts"  # fitted models (joblib)
    # Day boundaries for reports and date filters (an IANA zone name).
    restaurant_tz: str = "Asia/Kathmandu"
    log_level: str = "INFO"

    @property
    def data_source(self) -> str:
        """'demo' when connected to a seeded demo database (name ends in _demo); results are labelled with it."""
        return "demo" if (make_url(self.database_url).database or "").endswith("_demo") else "real"

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]


settings = Settings()
