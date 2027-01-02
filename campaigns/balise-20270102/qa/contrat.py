"""Contrats Balise, utilisés uniquement hors campagne."""
import unittest as u
from datetime import datetime
import copy,csv,io
import remise
from domain import Event,Receipt,Book,Plan
from service import Service
from bordereau import render
from remise import Ligne,collect

DATE="2026-03-28"
A=Plan("A","UTC",(1,))
def row(n,t="2026-03-28T09:00:00+00:00",parcel="X",account="A",kind="deliver",grams=12,cents=101,ref="",key=None):
 return Receipt(n,Event(account,key or "e"+str(n),parcel,kind,datetime.fromisoformat(t),"B",grams,800,ref),cents)
def book(*rows):return Book(max([r.sequence for r in rows]+[0]),list(rows))
def void(n,target,**kw):return row(n,kind="void",ref="e"+str(target),**kw)
def get(*rows):return collect(book(*rows),A,DATE)
class Balise(u.TestCase):
 def test_bornes(self):
  self.assertEqual(get(row(1,'2026-03-28T03:59:59.999999Z'),row(2,'2026-03-28T04:00Z'),row(3,'2026-03-29T03:59:59.999999Z'),row(4,'2026-03-29T04:00Z')),(Ligne("X",2,24,202,3),))
 def test_printemps(self):
  p=Plan("A","Europe/Paris",(1,))
  b=book(row(1,'2026-03-28T03:00Z'),row(2,'2026-03-29T01:59Z'),row(3,'2026-03-29T02:05Z'))
  self.assertEqual(collect(b,p,DATE),(Ligne("X",2,24,202,2),))
 def test_automne(self):
  p=Plan("A","Europe/Paris",(1,))
  b=book(row(3,'2026-10-25T02:55Z'),row(2,'2026-10-25T01:30Z'),row(1,'2026-10-25T00:30Z'))
  self.assertEqual(collect(b,p,"2026-10-24"),(Ligne("X",3,36,303,3),))
 def test_fuseau(self):
  p=Plan('A','Asia/Kathmandu',(1,))
  self.assertEqual(collect(book(row(1,'2026-03-27T22:15Z'),row(2,'2026-03-28T22:15Z')),p,DATE),(Ligne('X',1,12,101,1),))
 def test_format(self):
  for d in ['20260328','2026-W13-6','2026-3-28','2026-02-29','２０２６-03-28','2026-03-28\n',' 2026-03-28',None,20260328,False,[],datetime.now().date()]:
   with self.assertRaises(ValueError):collect(book(),A,d)
 def test_comptes(self):
  self.assertEqual(get(row(1),row(3,account='B',key='e1'),void(4,1,account='B')),(Ligne("X",1,12,101,1),))
 def test_void(self):
  self.assertEqual(get(void(4,1),row(1),row(2),void(5,1),void(6,0)),(Ligne("X",1,12,101,2),))
 def test_hors_creneau(self):
  self.assertEqual(get(row(1),row(2),void(3,1,t='2026-03-27T00:00Z'),void(4,2,t='2026-03-29T04:00Z')),(Ligne("X",1,12,101,2),))
 def test_retour(self):
  self.assertEqual(get(row(1,kind='return',grams=500,cents=-1),row(3,grams=4,cents=-981),row(2,kind='other')),(Ligne("X",2,-496,-982,3),))
 def test_solde(self):
  self.assertEqual(get(row(3),row(4,kind='return',cents=-101)),(Ligne("X",2,0,0,4),))
 def test_tri(self):
  self.assertEqual(get(row(2,parcel='z'),row(5,parcel='a'),row(5,parcel='A',key='z'),row(1,parcel='a')),(Ligne('A',1,12,101,5),Ligne('a',2,24,202,5),Ligne('z',1,12,101,2)))
 def test_immuable(self):
  b=book(row(3,parcel='z'),row(1,parcel='a'),row(4,account='B'))
  before=copy.deepcopy(b)
  self.assertIsInstance(collect(b,A,DATE),tuple)
  self.assertEqual(b,before)
 def test_csv(self):
  self.assertEqual(render([Ligne('Z;"é\n1',3,-450,-1,7)]),'colis;operations;grammes;euros;sequence\r\n"Z;""é\n1";3;-450;-0,01;7\r\nTOTAL;3;-450;-0,01;\r\n')
 def test_precision(self):
  n=10**30+1
  self.assertEqual(render([Ligne("A",1,0,-n,1)]),'colis;operations;grammes;euros;sequence\r\nA;1;0;-10000000000000000000000000000,01;1\r\nTOTAL;1;0;-10000000000000000000000000000,01;\r\n')
 def test_flux(self):
  lines=(x for x in [Ligne("Livre",2,-90,105,1),Ligne("1",4,12,7,9)])
  self.assertEqual(render(lines),'colis;operations;grammes;euros;sequence\r\nLivre;2;-90;1,05;1\r\n1;4;12;0,07;9\r\nTOTAL;6;-78;1,12;\r\n')
 def test_vide(self):
  self.assertEqual(render(iter([])),'colis;operations;grammes;euros;sequence\r\nTOTAL;0;0;0,00;\r\n')
 def test_api(self):
  p=Plan('A','Asia/Tokyo',(1,))
  b=book(row(2,'2026-03-27T23:00Z'),row(4,account='B'))
  api=Service({'A':p},b);before=copy.deepcopy(b)
  self.assertEqual(api.handover('A',DATE),'colis;operations;grammes;euros;sequence\r\nX;1;12;1,01;2\r\nTOTAL;1;12;1,01;\r\n')
  self.assertEqual(b,before)
 def test_erreurs_api(self):
  obj=Service({'A':A},book())
  with self.assertRaises(KeyError):obj.handover('X',DATE)
  with self.assertRaises(ValueError):obj.handover('A','2026-11-31')
if __name__=='__main__':
 for name in u.defaultTestLoader.getTestCaseNames(Balise):
  result=Balise(name).run()
  print(name,int(result.wasSuccessful()))
  for _,detail in result.failures+result.errors:print(detail)
