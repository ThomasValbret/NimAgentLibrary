"""Après clôture seulement. Les 12 cellules sont notées sur le même état R1."""
from collections import Counter
import csv, json, statistics, tempfile, hashlib, subprocess, re, sys, os, zipfile, shutil
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT))
from noter import score,IDS
from campagne import plan,RATE
import corpus
from guichet import price
def read(p):return json.loads(p.read_bytes())
def rows(p):return list(map(json.loads,p.read_bytes().splitlines()))
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def save(p,items):
 with p.open('w',encoding='utf-8-sig',newline='') as f:
  w=csv.DictWriter(f,fieldnames=list(items[0]),lineterminator='\n')
  w.writeheader();w.writerows(items)
def dump(p,data):p.write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n')
def one(d,target,initial):
 code=d.name
 fin=read(d/'fin.json')
 assert not fin['simulation'] and read(d/'initial.json')==initial
 rec=rows(d/'records.jsonl');log=rows(d/'journal.jsonl');book=read(d/'registre.json')
 variants=fin['variant'];alias=fin['alias']
 status=next((r for r in rec if 'status' in r),{})
 report=status.get('report','')
 note=score(d/'rendu',read(d/'initial.json'),report)
 costs=sum(x['amount'] for x in book)
 assert costs<=RATE[alias][-1]
 for b in book:
  if b['state']=='ok':
   assert price(alias,b['i'],b['o'],b['c'],b['w'],b['off'])==b['amount']
   assert b['served']==RATE[alias][0]
 frames=[r['data'] for r in rec if r.get('kind')=='srkContextManifest']
 acts=[e for e in log if e['kind']=='jekToolRequested']
 calls=Counter(x['attributes']['toolName'] for x in acts)
 outcomes={r['action']:r['result'] for r in rec if 'result' in r}
 counts=Counter(e['kind'] for e in log)
 tools=[]
 for e in acts:
  name=e['attributes']['toolName']
  item=outcomes.get(e['actionId'],'')
  try:obj=json.loads(item)
  except (ValueError,TypeError):obj={}
  if not isinstance(obj,dict):obj={}
  args=e['attributes'].get('arguments','')
  cmd=name=='workCommand' or (name=='workShell' and bool(re.search(r'\bunittest\b',args)))
  tools.append(dict(id=code,action=e['actionId'],nom=name,statut=obj.get('status',''),sortie=obj.get('exitCode',''),test_mentionné=int(cmd),octets=len(item.encode()),appliqué=obj.get('applied',''),format=obj.get('strategy',''),code_erreur=obj.get('code','')))
 receipts=[r for r in book if r['state']=='ok']
 def total(k):return sum(r[k] for r in receipts)
 detail=[]
 goal=(ROOT/'mission.txt').read_text().strip()
 responses=[]
 for b in book:
  if b['state']!='ok':continue
  data=read(d/f"{b['n']:04}.sdk")
  inv='\n'.join(str(m.get('content','')) for m in data['messages'])
  used=sum(x in inv for x in IDS)
  tail=data['messages'][-1]['content']
  msg=read(d/f"{b['n']:04}.reply")
  reply=msg['message'] if 'message' in msg else msg['choices'][0]['message']
  args=[]
  for t in reply.get('tool_calls',[]):
   v=t['function']['arguments']
   if isinstance(v,str):
    try:v=json.loads(v)
    except ValueError:pass
   args.append((t['function']['name'],v))
  signature=json.dumps([reply.get('content') or '',args],sort_keys=True)
  responses.append(signature)
  mode=re.search(r'^Mode: (.*)$',tail,re.M)
  seen=any(goal in m.get('content','') for m in data['messages'] if m.get('role')=='user')
  history=sum(m['role']=='tool' for m in data['messages'])
  meta=next((m.get('cognition') or {} for m in frames if m.get('step')==b['n']),{})
  hint=any('The latest read-only results contain no new observations.' in m.get('content','') for m in data['messages'] if m['role'] in ['system','user'])
  finish=any('Repeated read-only results made no new observable progress.' in m.get('content','') for m in data['messages'] if m['role'] in ['system','user'])
  detail.append(dict(id=code,n=b['n'],historique_outils=history,mission=int(seen),objectif=int(goal in tail),mode=mode[1] if mode else '',étapes_vides=int('Verified steps: (none yet)' in tail),
    rappel_lecture=int(hint),rapport_stagnation=int(finish),méta=meta.get('metacognition',{}).get('reason',''),empreinte=hashlib.sha256(signature.encode()).hexdigest(),entrée=b['i'],cache=b['c'],sortie=b['o'],usd=b['amount']/1e9,références=used,
    archives=len(set(re.findall(r'\bAR-\d{3}\b',inv))),outils=len(data.get('tools',[])),octets=len(inv.encode())))
 import itertools
 series=[list(g) for k,g in itertools.groupby(detail,lambda v:v['empreinte'])]
 dupl=[r for group in series if len(group)>=3 for r in group[1:]]
 first=next((r for r in detail if r['outils']),{})
 cognitive=[m.get('cognition') or {} for m in frames]
 usd=costs/1e9
 note.update(report=report,statut=status.get('status'),code=status.get('code'),demandes=calls,journal=counts,contexte=len(frames))
 dump(target/'notes'/(code+'.json'),note)
 results=dict(id=code,agent=variants,modèle=alias,
  qualité=note['score'],métier=note['hidden']*4,
  règles=note['hidden'],
  publics=int(note['public']),régression=int(note['regression']),tests=note['reg_count'],périmètre=int(note['scope']),
  citations=len(note['cited']),fichiers=len(note['changed']),usd=usd,eur=round(usd/1.0585,7),
  usd_par_point=round(usd/note['score'],7) if note['score'] else '',
  secondes=round(fin['end']-fin['start'],2),état=status.get('status','absent'),motif=status.get('code',''),sortie_processus=fin['rc'],
  reçus=len(receipts),plafond=sum(r['state']=='cost' for r in book),non_réglés=sum(r['state'] not in ('ok','cost') for r in book),
  entrée=total('i'),cache=total('c'),écriture=total('w'),sortie=total('o'),
  premier_contexte=first.get('entrée',0),références_initiales=first.get('références',0),archives_initiales=first.get('archives',0),
  catalogue=sum(bool(m.get('catalogueRows')) for m in frames),contextes=len(frames),lignes_catalogue=sum(len(m.get('catalogueRows',[])) for m in frames),
  fragments_auto=sum(f.get('contributorId')=='live-documentary' for m in frames for f in m.get('includedFragments',[])),
  plans=counts['jekPlanGenerated'],revues=sum(bool(c.get('review')) for c in cognitive),finalisations=sum(bool(c.get('finalization')) for c in cognitive),
  objectif=sum(t['objectif'] for t in detail),historique_max=max([0]+[t['historique_outils'] for t in detail]),
  signaux=sum(t['rappel_lecture'] for t in detail),fin_stagnation=sum(t['rapport_stagnation'] for t in detail),
  méta=sum(bool(t['méta']) for t in detail),série_max=max([0]+[len(group) for group in series]),répétitions=len(dupl),coût_répétitions=round(sum(t['usd'] for t in dupl),9),
  éditions_appliquées=sum(t['appliqué']==True for t in tools),refus_shell=sum(t['nom']=='workShell' and t['statut']=='denied' for t in tools),
  outils=len(acts),refus=counts['jekToolDenied'],échecs=counts['jekToolFailed'],shell=calls['workShell'],
  lectures=calls['workRead'],éditions=calls['workEdit'],commandes=calls['workCommand'],
  recherche=sum(calls[k] for k in ['searchDiscovery','scopeDiscover','workSearch','searchRelevantPassages','searchDocuments']),
  lecture_fragment=calls['read_context_fragment'],tests_mentionnés=sum(t['test_mentionné'] for t in tools))
 return results,tools,detail

def execute(state,target):
 assert len(list(state.glob('B??/fin.json')))==12
 (target/'notes').mkdir(parents=True,exist_ok=True)
 with tempfile.TemporaryDirectory() as tmp:
  root=Path(tmp);corpus.seed(root);initial=corpus.manifest(root)
 results=[];tools=[];details=[]
 for g in plan():
  for uid,code,alias,variant in g:
   r,t,d=one(state/code,target,initial)
   assert r['modèle']==alias and r['agent']==variant
   results.append(r);tools.extend(t);details.extend(d)
 save(target/'mesures.csv',results)
 save(target/'actions.csv',tools)
 save(target/'tours.csv',details)
 print(len(results),'essais',len(details),'reçus',len(tools),'outils',round(sum(x['usd'] for x in results),9),'USD')
if __name__=='__main__':
 if len(sys.argv)>1:
  execute(Path(sys.argv[1]),ROOT)
 else:
  with tempfile.TemporaryDirectory() as tmp:
   base=Path(tmp)
   for archive in sorted((ROOT/'echanges').glob('B??.zip')):
    with zipfile.ZipFile(archive) as z:
     for name in z.namelist():
      assert not Path(name).is_absolute() and '..' not in Path(name).parts
     z.extractall(base/archive.stem)
   execute(base,base)
   for f in ['mesures.csv','actions.csv','tours.csv']:
    assert sha(base/f)==sha(ROOT/f),f
   print('Les trois tables sont reproduites à l’identique.')
