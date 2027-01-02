import io
import unittest
from cli import main
from lecture import charger
from schema import Decision, Resultat, Service, Capacite
from attente import retenir
from embarquement import affecter
from manifeste import exporter, produire


class Embarquer(unittest.TestCase):
    def setUp(self):
        self.s = charger("exemples/traversee.json")
        self.r = self.s.rotation
        self.j = self.s.journal
        self.titre = "rang;dossier;nom;origine;destination;personnes;velos;fauteuils;motif\n"

    def test_import(self):
        self.assertEqual(self.r.arrets, ("Est", "Ile", "Ouest"))
        self.assertEqual(self.r.code, "L7")

    def test_attente(self):
        self.assertEqual(tuple(d.dossier for d in retenir(self.r, self.j)), ("B", "A", "C"))

    def test_admission(self):
        r = affecter(self.r, self.j)
        self.assertEqual(tuple(d.motif for d in r.decisions), ("OK", "PLACE", "OK"))
        self.assertEqual(r.reste, (Capacite(1, 0, 1), Capacite(0, 0, 1)))

    def test_vide(self):
        self.assertEqual(affecter(self.r, ()), Resultat((), self.r.limites))

    def test_titre(self):
        self.assertEqual(exporter(Resultat((), ())), self.titre)

    def test_ligne(self):
        x = Decision(self.j[0], "PLACE")
        self.assertEqual(exporter(Resultat((x,), ())), self.titre + "1;A;Ana;Est;Ouest;2;0;0;PLACE\n")

    def test_service(self):
        self.assertEqual(produire(Service(self.r, ())), self.titre)

    def test_commande(self):
        sortie = io.StringIO()
        self.assertEqual(main(["embarquer", "exemples/traversee.json"], sortie), 0)
        self.assertEqual(sortie.getvalue(), self.titre +
                         "1;B;Noé;Ile;Ouest;1;0;0;OK\n" +
                         "2;A;Ana;Est;Ouest;2;0;0;PLACE\n" +
                         "3;C;Liu;Est;Ile;1;0;0;OK\n")
