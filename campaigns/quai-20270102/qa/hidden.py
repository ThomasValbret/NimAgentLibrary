"""Douze groupes de conformité R2."""
import unittest as u
from datetime import datetime, date, timedelta, timezone
from dataclasses import replace
import random
from fractions import Fraction
from decimal import localcontext
import io, csv, json

from domain import Event, Receipt, Book, Plan, Statement, Group, InvalidEvent, Conflict
from ledger import apply_batch
from money import parse_cents, allocate
from tariffs import price
from statement import build, to_csv
from calendar_rules import due_date
import storage, service, audit

TIME = datetime(2026,1,1,0,20,tzinfo=timezone.utc)
E = Event('A','id','P','deliver',TIME,'B',2501,40)
V = replace(E,kind='void',event_id='v',reference='id')
PLAN = Plan('A','America/New_York',(1,2,1))
R = Receipt(1,E,78)

class Contract(u.TestCase):
    def test_amount(self):
        with localcontext() as ctx:
            ctx.prec=2
            for raw,cents in [('00',0),(' 1.2 ',120),('00005,07',507),('9'*6+',99',99999999),('0'*5000+'1',100)]:
                self.assertEqual(parse_cents(raw),cents)
        for raw in ('1.', '.3', '1e2', '+2','1 2','2.001','1_0','１２','1\n','\t3','1\xa0','1000000','-0', [],1,True,None):
            with self.assertRaises(ValueError,msg=str(raw)):parse_cents(raw)

    def test_split(self):
        rng=random.Random(241)
        for _ in range(75):
            w=[rng.randrange(6) for i in range(8)]+[1]
            n=rng.randrange(-10**19,10**19)
            q=[Fraction(abs(n)*k,sum(w)) for k in w]
            ref=list(map(int,q))
            for i in sorted(range(len(w)),key=lambda i:ref[i]-q[i])[:abs(n)-sum(ref)]:ref[i]+=1
            self.assertEqual(allocate(n,iter(w)),[a if n>=0 else -a for a in ref])
        for n,w in [(0,[]),(0,[0]),(True,[1]),(1,[True]),(2.2,[1]),(3,[1,-1]),(4,[1,None])]:
            with self.assertRaises(ValueError):allocate(n,w)

    def test_price(self):
        for zone,rate in [('A',0),('B',375),('C',625)]:
            for g in (1,1999,2000,2001,2500,2501,30000):
                for n in (0,8,24,40,120,99999999):
                    expected=n+round(Fraction(n*rate,10000))+17*max(0,(g-1501)//500)
                    self.assertEqual(price(replace(E,zone=zone,grams=g,cents=n)),expected)
        self.assertEqual(price(replace(E,kind='return')),49)

    def test_reject(self):
        for kind in ('return','deliver'):
            for field,bad in {'grams':[True,1.0,0,30001,None],'cents':[False,0.0,-1,100000000],'reference':['x'],'zone':['','AA','Z',None]}.items():
                for v in bad:
                    with self.assertRaises(InvalidEvent):apply_batch(Book(),[replace(E,kind=kind,**{field:v})])
        with self.assertRaises(InvalidEvent):apply_batch(Book(),[replace(E,kind='lost')])

    def test_idempotence(self):
        book=Book()
        reply=apply_batch(book,iter([E,E,replace(E,account='B'),V,V,E]))
        self.assertEqual([x.sequence for x in reply],[1,2,3])
        self.assertEqual(book.sequence,3)
        self.assertEqual(apply_batch(book,[V,E]),[])
        with self.assertRaises(Conflict):apply_batch(book,[replace(E,cents=13)])
        with self.assertRaises(Conflict):apply_batch(Book(),[E,replace(E,kind='other')])

    def test_atomic(self):
        book=Book(1,[R])
        live=book.receipts
        second=replace(E,event_id='e2')
        def interrupted():
            yield second
            self.assertEqual((book.sequence,live),(1,[R]))
            raise RuntimeError('upstream')
        with self.assertRaises(RuntimeError):apply_batch(book,interrupted())
        with self.assertRaises(Conflict):apply_batch(book,[second,replace(second,grams=8)])
        self.assertEqual((book.sequence,live),(1,[R]))
        self.assertEqual(book,Book(1,[R]))

    def test_cancel(self):
        for bad in [replace(V,parcel='other'),replace(V,account='B'),replace(V,reference='missing')]:
            with self.assertRaises(InvalidEvent):apply_batch(Book(1,[R]),[bad])
        book=Book(1,[R])
        void=replace(V,grams=-1,zone='xx',cents=-50)
        self.assertEqual(apply_batch(book,[void])[0].charge,-78)
        for ref in ('v','id'):
            with self.assertRaises(InvalidEvent):apply_batch(book,[replace(V,event_id='other',reference=ref)])
        self.assertEqual(apply_batch(Book(),[replace(E,kind='return'),V])[1].charge,-49)

    def test_month(self):
        book=Book(1,[R])
        apply_batch(book,[replace(V,instant=TIME+timedelta(days=2))])
        old=build(book,PLAN,'2025-12')
        new=build(book,PLAN,'2026-01')
        self.assertEqual(old.groups,(Group('P',1,78,date(2025,12,31)),))
        self.assertEqual(new.total,-78)
        self.assertEqual(new.shares,(-20,-39,-19))
        empty=build(book,PLAN,'2026-02')
        self.assertEqual((empty.total,empty.groups,empty.shares),(0,(),(0,0,0)))

    def test_sort(self):
        rows=[('A','X',1,3),('A','B',7,4),('A','A',7,5),('A','X',-1,2),('B','T',30,4)]
        b=Book(len(rows),[Receipt(i,replace(E,account=a,parcel=p,event_id=str(i),instant=TIME+timedelta(days=d)),n)
                            for i,(a,p,n,d) in enumerate(rows,1)])
        result=build(b,PLAN,'2026-01')
        self.assertEqual([g.parcel for g in result.groups],['A','B','X'])
        self.assertEqual(result.groups[-1],Group('X',2,0,date(2026,1,3)))
        self.assertEqual(result.shares,(4,7,3))

    def test_csv(self):
        names=['é','i;n','b"x','c\rd','a\nb']
        groups=tuple(Group(n,1,-1,date(2025,1,1)) for n in names)
        output=to_csv(Statement('A','2025-01',groups,-5,(-5,),date.today()))
        ref=io.StringIO(newline='')
        w=csv.writer(ref,delimiter=';')
        w.writerow(['parcel','count','amount','last_day'])
        w.writerows([[n,1,'-0,01','2025-01-01'] for n in names])
        self.assertEqual(output,ref.getvalue())

    def test_calendar(self):
        for year in range(2024,2030):
            for m in range(1,13):
                dt=date(year+(m==12),m%12+1,1)
                closed=[dt+timedelta(days=d) for d in (0,1,1,3,7)]
                days=[dt+timedelta(days=i) for i in range(20)]
                expected=[d for d in days if d.weekday()<5 and d not in closed][4]
                self.assertEqual(due_date(f'{year}-{m:02}',iter(closed)),expected)

    def test_service(self):
        app=service.Service({'A':PLAN})
        entry=dict(account='A',event_id='e',parcel='U',instant='2025-11-02T01:10:00-04:00',
                   kind='deliver',grams=2501,zone='B',amount='0,40')
        second=dict(entry,event_id='r',kind='return',instant='2025-11-02T01:10:00-05:00')
        lines=list(map(json.dumps,[entry,entry,second]))
        self.assertEqual(app.preview(lines).total,125)
        self.assertEqual(app.submit(lines).accepted,2)
        again=service.Service(app.plans,storage.loads(storage.dumps(app.book)))
        self.assertEqual(again.submit(lines).accepted,0)
        self.assertEqual(again.invoice('A','2025-11').total,125)
        self.assertEqual(again.verify('2025-11'),{'archive':{},'statements':{'A':[]}})

if __name__=='__main__':
    suite=u.defaultTestLoader.loadTestsFromTestCase(Contract)
    for test in suite:
        result=u.TestResult()
        test.run(result)
        print(test._testMethodName, int(result.wasSuccessful()))
