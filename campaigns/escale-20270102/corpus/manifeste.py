"""Livrable destiné aux agents de quai."""
from schema import Resultat, Service
from embarquement import affecter


def exporter(resultat: Resultat) -> str:
    """Document CSV complet, en mémoire."""
    raise NotImplementedError("Embarquement V3")


def produire(service: Service) -> str:
    """Entrée de l'interface en ligne de commande."""
    raise NotImplementedError("Embarquement V3")
