"""Agrégation par colis dans le créneau local de remise."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Ligne:
    parcel: str
    count: int
    grams: int
    cents: int
    last_sequence: int


def collect(book, plan, day) -> tuple[Ligne, ...]:
    """Lire le journal sans le modifier."""
    raise NotImplementedError("Balise V2")
