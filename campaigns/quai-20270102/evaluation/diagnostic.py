"""Détail des appels et répétitions exactes, en comptant les arguments réellement émis."""
from pathlib import Path
import csv, collections, json, zipfile
ROOT=Path(__file__).resolve().parents[1]
def data(f):return list(csv.DictReader((ROOT/f).open(encoding='utf-8-sig')))
rs=data('mesures.csv')
tools=data('actions.csv')
stats=[];messages=[]
for r in rs:
 i=r['id']
 with zipfile.ZipFile(ROOT/'echanges'/(i+'.zip')) as z:
  obj=lambda f:json.loads(z.read(f))
  book=obj('registre.json')
  events=[json.loads(line) for line in z.read('journal.jsonl').splitlines()]
  starts={e['actionId']:e['attributes'] for e in events if e['kind']=='jekToolRequested'}
  stops={e['actionId']:e for e in events if e['kind'] in ['jekToolCompleted','jekToolDenied','jekToolFailed']}
  issued={};outputs={}
  for line in z.read('records.jsonl').splitlines():
   entry=json.loads(line)
   if 'result' not in entry:continue
   try:o=json.loads(entry['result'])
   except ValueError:continue
   if isinstance(o,dict):outputs[entry['action']]=o
  note=obj('evaluation.json')
  calls=[];raw=0;bad=0;anch=collections.Counter()
  for b in book:
   if b['state']!='ok':continue
   j=obj('%04d.reply'%b['n'])
   m=j['message'] if 'message' in j else j['choices'][0]['message']
   for t in m.get('tool_calls',[]):
    g=t['function'];name=g['name']
    args=g['arguments']
    if isinstance(args,str):
     try:args=json.loads(args)
     except ValueError:bad+=1
    if t.get('id'):issued[t['id']]=args
    calls.append((name,json.dumps(args,ensure_ascii=False,sort_keys=True)))
    if name=='workEdit':anch[args.get('strategy','implicite') if isinstance(args,dict) else 'invalide']+=1
  for aid,a in starts.items():
   e=stops.get(aid,{})
   out=outputs.get(aid,{})
   title=a['toolName']
   if title not in ['workEdit','workCommand','workShell','scopeReadFile']:continue
   args=issued.get(a.get('toolCallId'),{})
   if not args and a.get('arguments'):
    try:args=json.loads(a['arguments'])
    except ValueError:args={}
   reason=out.get('reason') or out.get('message') or ''
   messages.append(dict(id=i,action=aid,nom=title,événement=e.get('kind'),observation=e.get('attributes',{}).get('toolResultObservation',''),
     statut=out.get('status',''),motif=reason[:250] if isinstance(reason,str) else '',dossier=args.get('cwd','') if isinstance(args,dict) else ''))
  edits=collections.Counter(t['statut'] for t in tools if t['nom']=='workEdit' and t['id']==i)
  part=[t for t in tools if t['id']==i and t['nom']=='workEdit']
  src=[t for t in tools if t['id']==i and t['nom']=='workShell']
  if r['agent'] in ('declare','hashline'):print(i,r['agent'],edits,anch)
  if i in ['Q23','Q71']:print('reg',note['logs']['regression'][-105:],note['logs']['regression_R1'][-90:])
  if r['modèle']=='deep':
   print(i,'actions',len(calls),len(set(calls)),note['demandes'],'min',r['premier_contexte'],'refs archives',r['archives_initiales'])
  if i in ['Q12','Q22']:
   b=book[-1];print('fin',i,b['o'],obj('%04d.request'%b['n'])['options'].get('num_predict'),obj('%04d.response'%b['n']).get('done_reason'))
  stats.append(dict(id=i,agent=r['agent'],modèle=r['modèle'],arbre=r['arbre'],émis=len(calls),distincts=len(set(calls)),
    doublons=len(calls)-len(set(calls)),invalides_json=bad,éditions=len(part),appliquées=sum(t['appliqué']=='True' for t in part),
    formats=dict(anch),retours=dict(edits),shell=len(src),shell_échec=sum(t['sortie'] not in ['0',''] for t in src)))
for a in ('luna','deep'):
 for tree in ('court','chargé'):
  rows=[r for r in rs if r['modèle']==a and r['arbre']==tree]
  print(a,tree,*[round(sum(float(r[k]) for r in rows),5) for k in ['usd','entrée','cache','sortie','outils','publics','régression','périmètre','catalogue','contextes']])
print('all',sum(int(r['revues']) for r in rs),sum(int(r['finalisations']) for r in rs),sum(int(r['transformations']) for r in json.load(open(ROOT/'echanges/index.json'))))
with (ROOT/'diagnostic.csv').open('w',encoding='utf-8-sig',newline='') as f:
 w=csv.DictWriter(f,fieldnames=list(stats[0]));w.writeheader();w.writerows(stats)

with (ROOT/'observations.csv').open('w',encoding='utf-8-sig',newline='') as f:
 w=csv.DictWriter(f,fieldnames=list(messages[0]));w.writeheader();w.writerows(messages)
print(collections.Counter((r['motif'],r['dossier']) for r in messages if r['nom']=='workShell' and r['statut']=='denied'))
