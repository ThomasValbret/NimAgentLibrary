"""Contrastes appariés par modèle et environnement. Aucun score n'est normalisé par la réussite."""
import csv,json,hashlib,zipfile,re,statistics,itertools
from pathlib import Path
from collections import Counter
ROOT=Path(__file__).resolve().parents[1]
def data(f):return list(csv.DictReader((ROOT/f).open(encoding='utf-8-sig')))
def write(f,items):
 with (ROOT/f).open('w',encoding='utf-8-sig',newline='') as h:
  w=csv.DictWriter(h,fieldnames=list(items[0]));w.writeheader();w.writerows(items)
runs=data('mesures.csv')
def key(r):return r['modèle'],r['arbre'],r['agent']
slots={key(r):r for r in runs}
assert len(slots)==28
def idx(m,b,a):return slots[m,b,a]
def frontier(group,r):
 x,y=map(float,(r['usd'],r['qualité']))
 return int(not any(float(s['usd'])<=x and float(s['qualité'])>=y and (float(s['usd'])<x or float(s['qualité'])>y) for s in group))
models=['luna','deep']
agents=['temoin','plan','methodes','finalisation','progressif','declare','hashline']
trees=['court','chargé']
cols=['qualité','métier','usd','entrée','cache','sortie','secondes','reçus','outils','premier_contexte','lignes_catalogue','fragments_auto','plans','revues','finalisations','éditions']
def diff(r,s):return {'écart_'+k:round(float(r[k])-float(s[k]),9) for k in cols}
costs=[];effects=[];noise=[];starts=[];tests=[]
for m,b in itertools.product(models,trees):
 group=[idx(m,b,a) for a in agents]
 for r in group:
  a=r['agent']
  dom=frontier(group,r)
  report=json.loads((ROOT/'notes'/(r['id']+'.json')).read_bytes())
  for cluster,results in report['groups'].items():
   for name,v in results.items():tests.append(dict(id=r['id'],agent=a,modèle=m,arbre=b,suite=cluster,test=name,réussi=v))
  costs.append(dict(id=r['id'],agent=a,modèle=m,arbre=b,qualité=r['qualité'],usd=r['usd'],non_dominé=dom))
  if a!='temoin':
   refs=['temoin']+({'hashline':['declare'],'finalisation':['methodes']}.get(a,[]))
   for comp in refs:
    ref=idx(m,b,comp)
    effects.append(dict(id=r['id'],agent=a,modèle=m,arbre=b,référence=ref['id'],comparé_à=comp,**diff(r,ref)))
  if b=='chargé':
   ref=idx(m,'court',a)
   noise.append(dict(agent=a,modèle=m,court=ref['id'],chargé=r['id'],**diff(r,ref)))
  with zipfile.ZipFile(ROOT/'echanges'/(r['id']+'.zip')) as z:
   d=json.loads(z.read('0001.sdk'))
   t=json.dumps(d,ensure_ascii=False,sort_keys=True)
   c=dict(d)
   c['messages']=[dict(x,content=re.sub(r'(cat:|revision=")[a-f0-9]{16,}',r'\1X',x.get('content',''))) for x in d['messages']]
   s=json.dumps(c,ensure_ascii=False,sort_keys=True)
   starts.append(dict(id=r['id'],agent=a,modèle=m,arbre=b,
     empreinte_json_triée=hashlib.sha256(t.encode()).hexdigest(),
     empreinte_hors_références=hashlib.sha256(s.encode()).hexdigest(),octets=len(t.encode())))
write('frontières.csv',costs)
write('contrastes.csv',effects)
write('bruit.csv',noise)
write('cas.csv',tests)
write('départs.csv',starts)
assert len(tests)==28*(12+8+8)
for m,b in itertools.product(models,trees):
 group=[r for r in starts if r['modèle']==m and r['arbre']==b and r['agent'] in ('temoin','methodes','finalisation')]
 print(m,b,'départs distincts hors références',len({r['empreinte_hors_références'] for r in group}),'non dominés',','.join(v['id'] for v in costs if v['modèle']==m and v['arbre']==b and v['non_dominé']))
print('Cas les plus souvent en échec',Counter(r['suite']+'/'+r['test'] for r in tests if not r['réussi']).most_common(6))
