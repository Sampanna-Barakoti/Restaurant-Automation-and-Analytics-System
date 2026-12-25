"""Imports every model so Base.metadata is complete (used by Alembic and tests)."""

from app.core.db import Base  # noqa: F401
from app.modules.billing.models import *  # noqa: F401,F403
from app.modules.inventory.models import *  # noqa: F401,F403
from app.modules.menu.models import *  # noqa: F401,F403
from app.modules.ml.models import *  # noqa: F401,F403
from app.modules.offers.models import *  # noqa: F401,F403
from app.modules.orders.models import *  # noqa: F401,F403
from app.modules.suppliers.models import *  # noqa: F401,F403
from app.modules.tables.models import *  # noqa: F401,F403
from app.modules.users.models import *  # noqa: F401,F403
from app.modules.waste.models import *  # noqa: F401,F403
