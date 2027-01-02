"""Décision pour une rotation. L'entrée est un journal brut."""
from schema import Rotation, Demande, Resultat
from attente import retenir


def affecter(rotation: Rotation, journal: tuple[Demande, ...]) -> Resultat:
    """Produire les décisions et le reliquat de chaque tronçon."""
    raise NotImplementedError("Embarquement V3")
