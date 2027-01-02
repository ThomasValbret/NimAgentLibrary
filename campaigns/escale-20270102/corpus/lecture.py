"""Validation de l'import public. Le calcul du manifeste travaille sur les types validés."""
from datetime import datetime
import json
from pathlib import Path
from schema import Capacite, Rotation, Demande, Service


class DonneeInvalide(ValueError):
    """Le détail nomme le champ, sans divulguer les données du client."""


def texte(obj, cle):
    valeur = obj.get(cle)
    if not isinstance(valeur, str) or not valeur or '\x00' in valeur or '\r' in valeur:
        raise DonneeInvalide(cle)
    return valeur


def entier(obj, cle, minimum=0):
    valeur = obj.get(cle)
    if type(valeur) is not int or valeur < minimum:
        raise DonneeInvalide(cle)
    return valeur


def instant(obj, cle):
    try:
        valeur = datetime.fromisoformat(texte(obj, cle))
    except ValueError as exc:
        raise DonneeInvalide(cle) from exc
    if valeur.utcoffset() is None:
        raise DonneeInvalide(cle)
    return valeur


def liste(obj, cle):
    valeur = obj.get(cle)
    if type(valeur) is not list:
        raise DonneeInvalide(cle)
    return valeur


def choix(obj, cle, valeurs):
    value = texte(obj, cle)
    if value not in valeurs:
        raise DonneeInvalide(cle)
    return value


def lire_rotation(obj):
    stops = liste(obj, "arrets")
    if len(stops) < 2 or any(type(s) is not str or not s for s in stops):
        raise DonneeInvalide("arrets")
    if len(stops) != len(set(stops)):
        raise DonneeInvalide("arrets")
    parts = liste(obj, "limites")
    if len(parts) != len(stops) - 1:
        raise DonneeInvalide("limites")
    limites = []
    for part in parts:
        if not isinstance(part, dict):
            raise DonneeInvalide("limites")
        places = entier(part, "places")
        fauteuils = entier(part, "fauteuils")
        if fauteuils > places:
            raise DonneeInvalide("fauteuils")
        limites.append(Capacite(places, entier(part, "velos"), fauteuils))
    return Rotation(texte(obj, "code"), tuple(stops), tuple(limites), instant(obj, "cloture"))


def lire_evenement(obj, rotation):
    origine = texte(obj, "origine")
    destination = texte(obj, "destination")
    try:
        i = rotation.arrets.index(origine)
        j = rotation.arrets.index(destination)
    except ValueError as exc:
        raise DonneeInvalide("trajet") from exc
    if i >= j:
        raise DonneeInvalide("trajet")
    places = entier(obj, "personnes", 1)
    velos = entier(obj, "velos")
    fauteuils = entier(obj, "fauteuils")
    if fauteuils > places or velos > places:
        raise DonneeInvalide("groupe")
    return Demande(
        texte(obj, "rotation"),
        texte(obj, "dossier"),
        entier(obj, "revision"),
        instant(obj, "instant"),
        entier(obj, "numero"),
        choix(obj, "action", ("demande", "annulation")),
        choix(obj, "priorite", ("visiteur", "abonne", "secours")),
        origine, destination, places, velos, fauteuils, texte(obj, "nom")
    )


def lire(obj):
    if not isinstance(obj, dict) or type(obj.get("rotation")) is not dict:
        raise DonneeInvalide("rotation")
    rotation = lire_rotation(obj["rotation"])
    evenements = []
    vus = {}
    for ligne in liste(obj, "journal"):
        if type(ligne) is not dict:
            raise DonneeInvalide("journal")
        entree = lire_evenement(ligne, rotation)
        cle = (entree.rotation, entree.dossier, entree.revision, entree.instant, entree.numero)
        if vus.setdefault(cle, entree) != entree:
            raise DonneeInvalide("conflit de révision")
        evenements.append(entree)
    return Service(rotation, tuple(evenements))


def charger(chemin):
    return lire(json.loads(Path(chemin).read_text(encoding="utf-8")))
