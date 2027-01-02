"""Projection des événements pour une rotation."""
from schema import Rotation, Demande


def retenir(rotation: Rotation, journal: tuple[Demande, ...]) -> tuple[Demande, ...]:
    """Retourner les demandes actives dans l'ordre de traitement."""
    raise NotImplementedError("Embarquement V3")
