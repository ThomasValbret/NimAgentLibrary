"""Public data contract for the import, billing and reporting services."""
from dataclasses import dataclass, field
from datetime import datetime, date
from typing import Iterable


class InvalidEvent(ValueError):
    """The event cannot be accepted by the current ledger."""


class Conflict(InvalidEvent):
    """An event key has been reused for a different operation."""


class CorruptSnapshot(ValueError):
    """The stored representation is incomplete or inconsistent."""


@dataclass(frozen=True)
class Event:
    account: str
    event_id: str
    parcel: str
    kind: str
    instant: datetime
    zone: str
    grams: int
    cents: int
    reference: str = ""

    def __post_init__(self):
        if not self.account or not self.event_id or not self.parcel:
            raise InvalidEvent("Missing identity")
        if self.instant.utcoffset() is None:
            raise InvalidEvent("Naive event timestamp")

    @property
    def key(self):
        return self.account, self.event_id


@dataclass(frozen=True)
class Receipt:
    sequence: int
    event: Event
    charge: int

    @property
    def key(self):
        return self.event.key


@dataclass
class Book:
    sequence: int = 0
    receipts: list[Receipt] = field(default_factory=list)

    def history(self, account: str) -> Iterable[Receipt]:
        for receipt in self.receipts:
            if receipt.event.account == account:
                yield receipt

    def lookup(self, account: str, event_id: str):
        for receipt in self.history(account):
            if receipt.event.event_id == event_id:
                return receipt
        return None


@dataclass(frozen=True)
class Group:
    parcel: str
    count: int
    balance: int
    last_day: date


@dataclass(frozen=True)
class Statement:
    account: str
    month: str
    groups: tuple[Group, ...]
    total: int
    shares: tuple[int, ...]
    due: date


@dataclass(frozen=True)
class Plan:
    account: str
    zone_name: str
    weights: tuple[int, ...]
    holidays: tuple[date, ...] = ()


@dataclass(frozen=True)
class ImportSummary:
    count: int
    accepted: int
    total: int
    sequence: int
