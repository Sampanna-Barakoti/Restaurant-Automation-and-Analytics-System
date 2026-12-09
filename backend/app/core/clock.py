"""Restaurant-local dates. Timestamps are stored in UTC; days start at midnight in settings.restaurant_tz."""

from datetime import date, datetime, time, timedelta
from zoneinfo import ZoneInfo

from app.core.config import settings

TZ = ZoneInfo(settings.restaurant_tz)


def today() -> date:
    return datetime.now(TZ).date()


def day_range(from_: date | None, to: date | None) -> tuple[datetime, datetime]:
    """Inclusive local dates -> [start, end) as aware datetimes. Default: today."""
    start = from_ or today()
    end = (to or from_ or today()) + timedelta(days=1)
    return datetime.combine(start, time.min, TZ), datetime.combine(end, time.min, TZ)
