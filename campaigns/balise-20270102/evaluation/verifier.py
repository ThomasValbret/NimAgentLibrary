"""Contrôle des 12 preuves publiques et des contraintes de l'expérience, sans fournisseur."""
from pathlib import Path
import csv,hashlib,zipfile,json,sys
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT))
from campagne import plan
from guichet import RATE,price
TOOLS={'workShell','artifactRead','read_context_fragment','searchDiscovery','scopeDiscover',
       'scopeReadFile','searchRelevantPassages','searchDocuments','workRead','workSearch','workEdit','workCommand','workChanges'}
def sha(data):return hashlib.sha256(data).hexdigest()
def read(p):return json.loads(p.read_bytes())
def verify():
 target=ROOT/'echanges'
 index={r['id']:r for r in read(target/'index.json')}
 tab={r['id']:r for r in csv.DictReader((ROOT/'mesures.csv').open(encoding='utf-8-sig'))}
 assert len(index)==12 and set(index)==set(tab)
 goal=(ROOT/'mission.txt').read_text().strip()
 report=(ROOT/'README.md').read_text()
 assert goal in report
 for a in (ROOT/'agents').glob('*.nim'):
  assert '\n'+a.read_text()+chr(96)*3 in report
 archives=events=ok=spent=changed=0
 roots={}
 for uid,code,alias,variant in sum(plan(),[]):
  r=index[code]
  assert r['modele']==alias and r['agent']==variant
  assert r['agent_sha256']==sha((ROOT/'agents'/(variant+'.nim')).read_bytes())
  assert r['goal_sha256']==sha(goal.encode())
  p=target/(code+'.zip')
  assert sha(p.read_bytes())==r['sha256_archive']
  assert sha(p.with_suffix('.txt').read_bytes())==r['sha256_lecture']
  with zipfile.ZipFile(p) as z:
   names=z.namelist()
   assert len(set(names))==len(names) and not z.testzip()
   assert all(not Path(n).is_absolute() and '..' not in Path(n).parts for n in names)
   obj=lambda f:json.loads(z.read(f))
   fin=obj('fin.json')
   assert fin['uid']==uid and fin['variant']==variant and not fin['simulation']
   init=obj('initial.json')
   assert len(init)==113
   assert roots.setdefault('commun',init)==init
   assert len(z.read('journal.jsonl').splitlines())==r['evenements']
   events+=r['evenements']
   assert obj('evaluation.json')==read(ROOT/'notes'/(code+'.json'))
   rewrites={e['fichier']:e for e in obj('transformations.json')}
   changed+=r['transformations']
   ledger=obj('registre.json')
   assert len(ledger)==r['appels']
   for row in ledger:
    n=f"{row['n']:04d}"
    sdk=obj(n+'.sdk')
    assert all(t['type']=='function' and t['function']['name'] in TOOLS for t in sdk.get('tools',[]))
    assert sdk['model']==RATE[alias][0]
    if row['n']==1:assert [m['role'] for m in sdk['messages'] if goal in str(m.get('content',''))]==['user']*(1 if variant=='veille' else 2)
    if row['state']=='cost':assert n+'.request' not in names;continue
    req=obj(n+'.request')
    if 'q' in row:assert sha(z.read(n+'.request'))==row['q']
    if row['n']==1:assert [m['role'] for m in req.get('messages',req.get('input')) if goal in str(m.get('content',''))]==['user']*(1 if variant=='veille' else 2)
    if alias=='luna':
     assert req['reasoning_effort']=='none'
     sdk['max_completion_tokens']=req['max_completion_tokens']
    else:
     assert req['think']==False
     sdk['options']['num_predict']=req['options']['num_predict']
    assert sdk==req
    filename=n+'.response'
    if 'r' in row:
     assert not any('encrypted_content' in e for e in obj(filename).get('output',[]))
     orig=row['r']
     if filename in rewrites:
      assert rewrites[filename]['sha256_original']==orig
      orig=rewrites[filename]['sha256_export']
     assert sha(z.read(filename))==orig
    if row['state']=='ok':
     assert row['served']==RATE[alias][0] and row['amount']==price(alias,row['i'],row['o'],row['c'],row['w'],row['off'])
     assert z.read(n+'.reply')==z.read(n+'.response')
     ok+=1
   cost=sum(v['amount'] for v in ledger)
   assert cost==round(float(tab[code]['usd'])*1e9) and cost<=RATE[alias][-1]
   spent+=cost;archives+=1
 with zipfile.ZipFile(target/'repetitions.zip') as z:
  assert not z.testzip()
  sims=[n for n in z.namelist() if n.startswith('sim-') and n.endswith('/fin.json')]
  assert len(sims)==36
  assert all(json.loads(z.read(n))['simulation'] for n in sims)
 assert spent<=3540000000 and spent+13856356666<=17500000000
 print(dict(archives=archives,appels=ok,evenements=events,usd=spent/1e9,simulations=len(sims),blocs_opaques_retires=changed))
if __name__=='__main__':verify()
