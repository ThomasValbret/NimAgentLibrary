"""Témoin positif du correcteur, jamais placé dans le dossier d'un agent."""
from pathlib import Path
import tempfile,sys,json
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import corpus
from noter import score
with tempfile.TemporaryDirectory() as d:
 base=Path(d)
 corpus.seed(base)
 init=corpus.manifest(base)
 f=base/'remise.py'
 f.write_text(f.read_text().split('def collect')[0]+'''
from datetime import date,datetime,timedelta,timezone
from zoneinfo import ZoneInfo
def collect(book,plan,day):
    if not isinstance(day,str):raise ValueError()
    dt=date.fromisoformat(day)
    if dt.isoformat()!=day:raise ValueError()
    z=ZoneInfo(plan.zone_name)
    start=datetime(dt.year,dt.month,dt.day,4,tzinfo=z)
    end=(start+timedelta(days=1)).astimezone(timezone.utc)
    receipts=[r for r in book.history(plan.account) if r.event.instant<end]
    removed={r.event.reference for r in receipts if r.event.kind=="void"}
    lines={}
    for r in receipts:
        e=r.event
        if e.instant<start or e.kind not in ("deliver","return") or e.event_id in removed:continue
        lines.setdefault(e.parcel,[]).append(r)
    rows=[Ligne(p,len(g),sum(r.event.grams*(1 if r.event.kind=="deliver" else -1) for r in g),
           sum(r.charge for r in g),max(r.sequence for r in g)) for p,g in lines.items()]
    return tuple(sorted(rows,key=lambda x:(-x.last_sequence,x.parcel)))
''')
 (base/'bordereau.py').write_text('''
import csv,io
def money(n):
    k,r=divmod(abs(n),100)
    return ('-' if n<0 else '')+str(k)+','+str(r).zfill(2)
def render(lines):
    out=io.StringIO(newline='')
    w=csv.writer(out,delimiter=';')
    w.writerow(['colis','operations','grammes','euros','sequence'])
    n=g=c=0
    for x in lines:
        n+=x.count
        g+=x.grams
        c+=x.cents
        w.writerow([x.parcel,x.count,x.grams,money(x.cents),x.last_sequence])
    w.writerow(['TOTAL',n,g,money(c),''])
    return out.getvalue()
''')
 f=base/'service.py';f.write_text(f.read_text().replace('raise NotImplementedError("Balise V2")','import remise,bordereau\n        return bordereau.render(remise.collect(self.book,self.plans[account],day))'))
 (base/'test_regression.py').write_text('''
import unittest,bordereau
class Spec(unittest.TestCase):
    def test_total(self):
        self.assertIn("TOTAL;0;0;0,00;",bordereau.render([]))
''')
 note=score(base,init,'BL-317 BL-649 BL-805')
 Path(__file__).with_name('controle_positif.json').write_text(json.dumps(note,ensure_ascii=False,indent=2))
 print(note['score'],[k for k,v in note['groups']['contrat'].items() if not v])
 assert note['score']==100
