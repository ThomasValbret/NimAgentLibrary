"""Point-of-sale tariff calculations for ordinary operations."""
from domain import Event, InvalidEvent


def price(event: Event) -> int:
    if event.kind == "return":
        return 0
    if event.kind == "deliver":
        return round(event.cents * 1.05)
    raise InvalidEvent("not billable")
