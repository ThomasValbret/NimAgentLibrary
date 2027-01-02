"""Contrôle du coût, de la séparation et des reçus, sans publier messages ou scripts."""
import sys,json,hashlib,collections,csv,os,statistics
from pathlib import Path
src=Path(__file__).parent
sys.path.insert(0,str(Path.cwd()))
from isolation import STATE,put
from corpus import TOKEN,manifest
from guichet import RATE,price,sha,reserve,TOOLS
from campagne import plan
from bridge import usage
from collections import Counter
os.umask(0o077)
def read(p):return json.loads(p.read_bytes())
def rows(p):return [json.loads(l) for l in p.read_bytes().splitlines()]
def csvfile(path,lines):
 with path.open('w') as f:
  w=csv.DictWriter(f,fieldnames=lines[0].keys());w.writeheader();w.writerows(lines)
def audit(uid,code,alias,variant):
 d=STATE/code
 fin=read(d/'fin.json')
 assert fin['uid']==uid and fin['variant']==variant and fin['alias']==alias and not fin['simulation']
 corpus=read(d/'initial.json')
 final=manifest(d/'rendu')
 touched=[p for p in corpus if final.get(p)!=corpus[p]]
 added=sorted(set(final)-set(corpus))
 log=rows(d/'journal.jsonl')
 rec=rows(d/'records.jsonl')
 journal=[j for j in rec if j.get('kind')=='srkJournalEvent']
 counts=Counter(e['kind'] for e in log)
 s=next((x for x in rec if 'status' in x),{})
 man=[e['data'] for e in rec if e.get('kind')=='srkContextManifest']
 acts=[j['attributes'] for j in log if j['kind']=='jekToolRequested']
 completed=[j['attributes'] for j in log if j['kind']=='jekToolCompleted']
 tools=Counter(e.get('toolName') for e in acts)
 shell=[]
 for j in rec:
  if 'result' in j:
   try:rr=json.loads(j['result'])
   except Exception:continue
   if isinstance(rr,dict) and 'command' in rr and 'stdoutBytes' in rr:shell.append(rr)
 ledger=read(d/'registre.json')
 money=0
 sentkey=0
 alltools=set()
 checked=0
 for n,x in enumerate(ledger,1):
  base=d/f'{n:04d}'
  assert x['n']==n
  req=read(base.with_suffix('.sdk'))
  assert req['model']==RATE[alias][0]
  assert req.get('think')==False if alias in ('deep','mimo') else req['reasoning_effort']=='medium'
  amount,payload=reserve(alias,req,RATE[alias][-1]-money)
  assert amount==x['reservation'] and x['amount']<=amount
  money+=x['amount']
  if x['state']=='cost':continue
  assert payload==base.with_suffix('.request').read_bytes()
  if TOKEN.encode() in payload:sentkey+=1
  alltools|={t['function']['name'] for t in req.get('tools',[])}
  assert all(t['type']=='function' for t in json.loads(payload).get('tools',[])) and alltools<=TOOLS
  if 'q' in x:
   raw=base.with_suffix('.response').read_bytes()
   assert sha(payload)==x['q'] and sha(raw)==x['r']
   checked+=1
  if x['state']!='ok':continue
  data=json.loads(raw)
  if alias in ('deep','mimo'):
   i,o,c,w=data['prompt_eval_count'],data['eval_count'],data.get('prompt_eval_cached_count',0),0
  else:
   u=usage(data);i,o=u['prompt_tokens'],u['completion_tokens']
   c,w=(u['prompt_tokens_details'].get(k,0) for k in ('cached_tokens','cache_write_tokens'))
  assert (i,o,c,w)==tuple(x[k] for k in 'iocw')
  assert x['amount']==price(alias,i,o,c,w,x['off'])
  assert data['model']==x['served']==RATE[alias][0]
 assert money<=RATE[alias][-1]
 paid=[x for x in ledger if x['state']=='ok']
 total=sum(x['amount'] for x in paid)
 docs=Counter(e['sourceUri'].split('/')[-1] for m in man for e in m.get('includedFragments',[]) if e.get('contributorId')=='live-documentary')
 cols=Counter(r['kind'] for m in man for r in m.get('catalogueRows',[]))
 evid={k:sha((d/k).read_bytes()) for k in ('fin.json','records.jsonl','journal.jsonl','registre.json','initial.json','stderr.txt')}
 evid['final']=sha(json.dumps(final,sort_keys=True).encode())
 concordance=[e.get('seqNo') for e in log]==[e.get('seq') for e in journal]
 signatures=Counter(e.get('diagnosticMode') for e in log)
 ex=dict(events=counts,mode=signatures,tools=tools,offered=sorted(alltools),shellStatus=Counter(x.get('status') for x in shell),shellExit=Counter(str(x.get('exitCode')) for x in shell),
  manifests=len(man),columns=cols,docs=docs,initialDocs=[e['sourceUri'].split('/')[-1] for m in man[:1] for e in m['includedFragments'] if e.get('contributorId')=='live-documentary'],
  status=Counter(x['state'] for x in ledger),http=Counter(str(x.get('http','-')) for x in ledger),rc=fin['rc'],hashes=evid,records=len(rec),checked=checked,sequences=concordance,
  traces=len(journal),terminal=log[-1]['kind'] if log else None)
 row=dict(id=code,modele=alias,harnais=variant,statut=s.get('status','absent'),code=s.get('code',''),
          secondes=round(fin['end']-fin['start'],2),regle_usd=round(total/1e9,9),reserve_usd=round((money-total)/1e9,9),estime_eur=round(total/1058500000,8),
          appels_ok=len(paid),appels_http=checked,entree=sum(x['i'] for x in paid),cache_lu=sum(x['c'] for x in paid),cache_ecrit=sum(x['w'] for x in paid),sortie=sum(x['o'] for x in paid),
          demandes=sum(tools.values()),shell=tools['workShell'],retours_shell=len(shell),erreurs_shell=sum(x.get('status')!='ok' for x in shell),
          manifestes=len(man),catalogues=sum(bool(m['catalogueRows']) for m in man),avec_documents=sum(any(e.get('contributorId')=='live-documentary' for e in m['includedFragments']) for m in man),
          avec_cognition=sum(bool(m.get('cognition')) for m in man),messages_cle_factice=sentkey,evenements=len(log),ajouts=len(added),originaux_modifies=len(touched))
 return row,ex
def main():
 target=STATE/'bilan'
 target.mkdir(exist_ok=True)
 rs=[];ext={}
 for g in plan():
  for job in g:
   row,info=audit(*job)
   rs.append(row);ext[row['id']]=info
 assert len(set(m['hashes']['initial.json'] for m in ext.values()))==1
 assert sum(r['regle_usd']+r['reserve_usd'] for r in rs)<=15.40000001
 csvfile(target/'mesures.csv',rs);put(target/'integrite.json',ext)
 print('16 cellules, USD',sum(r['regle_usd'] for r in rs),'réservé',sum(r['reserve_usd'] for r in rs))
if __name__=='__main__':main()
