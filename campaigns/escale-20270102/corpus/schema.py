"""Types publics immuables. Une capacité est indépendante pour chaque tronçon."""
from dataclasses import dataclass
from datetime import datetime
from typing import Literal


@dataclass(frozen=True)
class Capacite:
    places: int
    velos: int
    fauteuils: int


@dataclass(frozen=True)
class Rotation:
    code: str
    arrets: tuple[str, ...]
    limites: tuple[Capacite, ...]
    cloture: datetime


@dataclass(frozen=True)
class Demande:
    rotation: str
    dossier: str
    revision: int
    instant: datetime
    numero: int
    action: Literal["demande", "annulation"]
    priorite: Literal["secours", "abonne", "visiteur"]
    origine: str
    destination: str
    personnes: int
    velos: int
    fauteuils: int
    nom: str


@dataclass(frozen=True)
class Decision:
    demande: Demande
    motif: str


@dataclass(frozen=True)
class Resultat:
    decisions: tuple[Decision, ...]
    reste: tuple[Capacite, ...]


@dataclass(frozen=True)
class Service:
    rotation: Rotation
    journal: tuple[Demande, ...]
