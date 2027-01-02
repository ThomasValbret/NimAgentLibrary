"""Public client contract. Deterministic receipt and time examples."""
import unittest
from datetime import datetime, timezone
from domain import Event, Book, Plan, Receipt
from service import Service
from remise import Ligne, collect
from bordereau import render


def demo(receipt=1):
    event = Event("A","X","P","deliver",datetime(2026,1,1,8,tzinfo=timezone.utc),"B",100,900)
    return Book(receipt,[Receipt(receipt,event,31)])


class Client(unittest.TestCase):
    def setUp(self):
        self.plan = Plan("A","UTC",(1,))

    def test_journal(self):
        self.assertEqual(collect(demo(),self.plan,"2026-01-01"),(Ligne("P",1,100,31,1),))

    def test_empty(self):
        self.assertEqual(collect(demo(),self.plan,"2026-01-02"),())

    def test_date(self):
        with self.assertRaises(ValueError):
            collect(demo(),self.plan,"2026-02-31")

    def test_total(self):
        self.assertEqual(render(iter([])), "colis;operations;grammes;euros;sequence\r\nTOTAL;0;0;0,00;\r\n")

    def test_service(self):
        api=Service({"A":self.plan},demo())
        self.assertIn("P;1;100;0,31;1\r\n",api.handover("A","2026-01-01"))

    def test_missing(self):
        with self.assertRaises(KeyError):
            Service({}).handover("inconnu","2026-01-01")

    def test_legacy(self):
        self.assertEqual(Service({"A":self.plan},demo()).summary()["sequence"],1)
