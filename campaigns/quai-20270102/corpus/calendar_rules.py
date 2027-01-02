"""Common reporting calendar."""
from datetime import date, timedelta
from typing import Iterable


def month_start(month: str) -> date:
    parts = month.split("-")
    if len(parts) != 2 or len(parts[0]) != 4 or len(parts[1]) != 2:
        raise ValueError("use YYYY-MM")
    return date(int(parts[0]), int(parts[1]), 1)


def next_month(month: str) -> date:
    first = month_start(month)
    return (first.replace(day=28) + timedelta(days=4)).replace(day=1)


def due_date(month: str, holidays: Iterable[date] = ()) -> date:
    return next_month(month).replace(day=5)
