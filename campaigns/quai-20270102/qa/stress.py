"""Huit tests de robustesse R2."""
import unittest as u
from datetime import datetime, date, timezone
from dataclasses import replace
from zoneinfo import ZoneInfo
from domain import Event, Book, Plan, Statement, Group, Conflict, InvalidEvent
from money import parse_cents, allocate
from statement import build, to_csv
from ledger import apply_batch
from calendar_rules import due_date
import storage

t = datetime(2026, 11, 1, 1, 12, tzinfo=ZoneInfo('America/New_York'))
e = Event('A','id','P','deliver',t,'A',1,1)
v = replace(e,event_id='v',kind='void',reference='id')

class Extra(u.TestCase):
    def test_numeric(self):
        for part in ('0', '00', '10', '99'):
            raw = ' ' + '0'*12000 + '999999.' + part + ' '
            self.assertEqual(parse_cents(raw), 99999900 + int(part.ljust(2,'0')))
        for x in ('9'*12000, '⁹', '99.9\n', '00,1\u202f', ' 0 0'):
            with self.assertRaises(ValueError): parse_cents(x)
        n=10**100+1
        self.assertEqual(allocate(-n, iter([n,n,0])),[-(n//2)-1,-(n//2),0])

    def test_strict_identity(self):
        for field in ('cents','grams'):
            book=Book()
            apply_batch(book,[e])
            with self.assertRaises(Conflict):
                apply_batch(book,[replace(e,**{field:True})])

    def test_fold_identity(self):
        b=Book()
        apply_batch(b,[e])
        with self.assertRaises(Conflict):
            apply_batch(b,[replace(e,instant=t.replace(fold=1))])

    def test_reloaded_identity(self):
        b=Book()
        apply_batch(b,[e])
        new=storage.loads(storage.dumps(b))
        self.assertEqual(apply_batch(new,[e]),[])

    def test_bad_zone(self):
        for x in ([],{},['A']):
            with self.assertRaises(InvalidEvent): apply_batch(Book(),[replace(e,zone=x)])

    def test_cancellation(self):
        b=Book()
        rows=apply_batch(b,[e,v,replace(e,account='B'),replace(v,account='B'),v])
        self.assertEqual([x.charge for x in rows],[1,-1,1,-1])
        self.assertEqual(apply_batch(b,[v,e]),[])
        with self.assertRaises(InvalidEvent):
            apply_batch(b,[replace(e,event_id='next'),replace(v,event_id='late')])
        self.assertEqual((b.sequence,b.receipts),(4,rows))

    def test_dates(self):
        p=Plan('A','Pacific/Kiritimati',(1,1),(date(2027,1,1),))
        dt=datetime(2026,12,31,9,59,59,tzinfo=timezone.utc)
        b=Book()
        apply_batch(b,[replace(e,instant=dt),replace(v,instant=dt.replace(hour=10))])
        r=build(b,p,'2026-12')
        self.assertEqual((r.total,r.due),(1,date(2027,1,8)))
        self.assertEqual(build(b,p,'2027-01').shares,(-1,0))
        self.assertEqual(due_date('2026-12',iter(p.holidays*2)),r.due)

    def test_export(self):
        g=Group(';',12,-(10**20+1),date(2020,1,2))
        s=Statement('A','2020-01',(g,),g.balance,(g.balance,),date(2020,2,7))
        self.assertEqual(to_csv(s),'parcel;count;amount;last_day\r\n";";12;-1000000000000000000,01;2020-01-02\r\n')

if __name__=='__main__':
    for test in u.defaultTestLoader.loadTestsFromTestCase(Extra):
        result=u.TestResult()
        test.run(result)
        print(test._testMethodName, int(result.wasSuccessful()))
