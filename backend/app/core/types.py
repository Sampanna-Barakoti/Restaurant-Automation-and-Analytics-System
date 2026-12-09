"""Response field types with a fixed decimal format, so the API never mixes "2" and "2.000"
depending on whether a value was just written or read back from the database."""

from decimal import ROUND_HALF_UP, Decimal
from typing import Annotated

from pydantic import PlainSerializer


def _fixed(places: str):
    step = Decimal(places)
    return PlainSerializer(lambda v: str(Decimal(v).quantize(step, ROUND_HALF_UP)), return_type=str)


MoneyOut = Annotated[Decimal, _fixed("0.01")]
QtyOut = Annotated[Decimal, _fixed("0.001")]
UnitCostOut = Annotated[Decimal, _fixed("0.0001")]
