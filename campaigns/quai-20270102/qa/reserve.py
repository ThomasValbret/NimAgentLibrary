"""Huit cas limites R2."""
import unittest as u
from datetime import datetime, date, timezone
from dataclasses import replace
from decimal import localcontext, Inexact
from domain import Event, Book, Plan, Conflict, InvalidEvent
from money import parse_cents, allocate
from statement import build, to_csv
from ledger import apply_batch
from calendar_rules import due_date
from tariffs import price

e=Event('Shop','1','S','deliver',datetime(2028,2,29,10,40,tzinfo=timezone.utc),'C',2001,8)
class Reserve(u.TestCase):
    def test_numeric(self):
        with localcontext() as ctx:
            ctx.prec=2
            ctx.traps[Inexact]=True
            for n in (0,1,7,9,10,50,91,99):
                self.assertEqual(parse_cents(' 0999999,%02d '%n),99999900+n)
            for raw in ('٠.5','00\x0b',' 1\x00','_9','1\t.2','99,９','\ufeff50'):
                with self.assertRaises(ValueError):parse_cents(raw)

    def test_apportionment(self):
        for m in (1, 23, 10**40):
            for d in (-1, 1):
                self.assertEqual(allocate(d*(7*m+4),iter([0,2,2,2,1])),[0,d*(2*m+1),d*(2*m+1),d*(2*m+1),d*(m+1)])
                self.assertEqual(allocate(d*(7*m+2),iter([0,2,2,2,1])),[0,d*(2*m+1),d*(2*m+1),d*(2*m),d*m])

    def test_pricing(self):
        # Exhaust tie classes for each zone at three surcharge boundaries.
        for zone,rate in [('B',375),('C',625)]:
            for grams,add in [(2000,0),(2500,17),(2501,34)]:
                for n in range(160):
                    units,rem=divmod(rate*n,10000)
                    plus=int(rem>5000 or (rem==5000 and units%2))
                    self.assertEqual(price(replace(e,zone=zone,grams=grams,cents=n)),n+units+plus+add)

    def test_rollback(self):
        b=Book()
        apply_batch(b,[e])
        before=b.receipts
        snapshot=tuple(before)
        def events():
            yield replace(e,event_id='2')
            self.assertEqual((b.sequence,tuple(before)),(1,snapshot))
            raise ArithmeticError('upstream')
        with self.assertRaisesRegex(ArithmeticError,'upstream'):apply_batch(b,events())
        self.assertEqual((b.sequence,tuple(b.receipts),tuple(before)),(1,snapshot,snapshot))

    def test_identity(self):
        b=Book()
        returned=replace(e,kind='return')
        v=replace(e,event_id='x',kind='void',reference='1',zone='?',cents=-50,grams=0)
        self.assertEqual([r.charge for r in apply_batch(b,[returned,v,returned,v])],[49,-49])
        with self.assertRaises(Conflict):apply_batch(b,[replace(returned,cents=8.0)])
        with self.assertRaises(Conflict):apply_batch(b,[replace(v,grams=False)])
        self.assertEqual(b.sequence,2)

    def test_international(self):
        b=Book()
        # UTC 10:40 on leap day is March in Kiritimati, February in Honolulu.
        v=replace(e,kind='void',reference='1',event_id='v',instant=datetime(2028,3,1,0,1,tzinfo=timezone.utc))
        apply_batch(b,[e,v])
        for zone,month,last in [('Pacific/Kiritimati','2028-03',date(2028,3,1)),('Pacific/Honolulu','2028-02',date(2028,2,29))]:
            s=build(b,Plan('Shop',zone,(1,0,2)),month)
            self.assertEqual((s.total,s.shares,len(s.groups)),(0,(0,0,0),1))
            self.assertEqual((s.groups[0].count,s.groups[0].last_day),(2,last))

    def test_export(self):
        b=Book()
        p='L\rQ\n;"😀'
        debit=replace(e,parcel=p)
        v=replace(debit,event_id='v',kind='void',reference='1',instant=datetime(2028,3,1,0,0,tzinfo=timezone.utc))
        apply_batch(b,[debit,v])
        s=build(b,Plan('Shop','UTC',(2,1)), '2028-03')
        self.assertEqual(to_csv(s),'parcel;count;amount;last_day\r\n"L\rQ\n;""😀";1;-0,25;2028-03-01\r\n')

    def test_year(self):
        # 1 Jan 2027 is Friday. Skip the first full workweek and Jan 1.
        days=[date(2027,1,i) for i in range(1,9)]
        self.assertEqual(due_date('2026-12',iter(days[::-1]+days)),date(2027,1,15))

if __name__=='__main__':
    for name in u.defaultTestLoader.getTestCaseNames(Reserve):
        print(name,int(Reserve(name).run().wasSuccessful()))
