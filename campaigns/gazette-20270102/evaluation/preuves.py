"""Dérivé des traces réservé à la consultation. Aucun argument ni extrait de fichier."""
from pathlib import Path
import sys,json,collections,re,os
sys.path.insert(0,str(Path.cwd()))
from isolation import STATE,put
from audit import csvfile,read,rows
from guichet import TOOLS,sha
os.umask(0o077)
def safe_tool(t):
 return t if t in TOOLS else 'autre'
def review(d):
 log=rows(d/'journal.jsonl')
 rec=rows(d/'records.jsonl')
 internal=[j for j in rec if j.get('kind')=='srkJournalEvent']
 ledger=read(d/'registre.json')
 match=all(e==dict(j['data'],seqNo=j['seq'],diagnosticMode='full') for e,j in zip(log,internal,strict=True))
 assert match
 checksum={}
 for f in sorted(d.iterdir()):
  if f.is_file() and f.suffix in ('.sdk','.request','.response','.reply','.json','.jsonl','.txt'):
   checksum[f.name]=sha(f.read_bytes())
 events=[]
 reasons=collections.Counter()
 for e in log:
  assert e['kind'].startswith('jek') and e['kind'].isalnum()
  a=e['attributes']
  reason=''
  if e['kind']=='jekToolDenied':
   reason={'Discovery root unavailable':'racine indisponible','Operation outside approved scope':'hors portée'}.get(e['message'],'autre refus')
   reasons[reason]+=1
  if e['kind']=='jekPolicyDecision' and a.get('reason') in ('authority_denied','repeated_observation','invalid_request','unresolved'):
   reason=a['reason']
  events.append([e['seqNo'],e['timestampMs']-log[0]['timestampMs'],e['kind'],safe_tool(a['toolName']) if a.get('toolName') else '',reason])
 manifest=[]
 for j in rec:
  if j.get('kind')!='srkContextManifest':continue
  m=j['data']
  counts=collections.Counter(v['kind'] for v in m['catalogueRows'])
  manifest.append(dict(step=m['step'],catalogue=dict(counts),outils=[safe_tool(n) for n in m['selectedToolNames']],selection=len(m['includedFragments']),omissions=len(m['omittedFragments']),cognition=bool(m.get('cognition'))))
 receipts=[{k:x[k] for k in ('n','state','amount','reservation','http','i','o','c','w','off') if k in x} for x in ledger]
 return dict(id=d.name,concordance=match,empreintes=checksum,refus=reasons,evenements=events,manifestes=manifest,reçus=receipts)
def prove(prefix):
 group=STATE/('serie-g/bilan' if prefix=='G' else 'bilan')
 t=group/'preuves'
 t.mkdir(exist_ok=True,parents=True)
 total=collections.Counter()
 for d in sorted(STATE.glob(prefix+'??')):
  if not d.is_dir():continue
  evidence=review(d)
  put(t/(d.name+'.json'),evidence)
  total.update(evidence['refus'])
  total['evenements']+=len(evidence['evenements'])
  total['manifestes']+=len(evidence['manifestes'])
  total['essais']+=1
  total['echanges']+=len(evidence['reçus'])
 assert total['essais']==16
 print(prefix,total)
if __name__=='__main__':
 for p in sys.argv[1:] or ('G','H'):prove(p)
