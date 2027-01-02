"""Contrôle séparé, entièrement simulé. Le script de réponses est fixé avant le lancement."""
import json,sys,tempfile,zipfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT))
import campagne,guichet,corpus
from exporter import put,load_keys
original=guichet.mock
def script(model,n,native,dest):
 assert native
 if n not in [3,4,5]:return original(model,n,native,dest)
 data=json.loads(original(model,1,native,dest))
 call=data['message']['tool_calls'][0]
 call['id']='sim'+str(n)
 args=dict(mode='argv',argv=['pwd'])
 if n==3:args['cwd']='/travail'
 if n==4:args['cwd']='.'
 call['function']['arguments']=args
 return json.dumps(data).encode()
def main():
 load_keys(Path(sys.argv[1]))
 with tempfile.TemporaryDirectory() as work:
  campagne.STATE=Path(work)
  guichet.mock=script
  campagne.mission((45229,'controle-1','deep','temoin','',True))
  d=Path(work)/'controle-1'
  rec=[json.loads(line) for line in (d/'records.jsonl').read_text().splitlines()]
  outputs=[json.loads(e['result']) for e in rec if 'result' in e][-3:]
  assert [x.get('status') for x in outputs]==['denied','ok','ok']
  assert outputs[0]['reason']=='invalid working directory'
  assert all(x['stdout'].strip()=='/travail' for x in outputs[1:])
  assert all(b['state']=='mock' and b['amount']==0 for b in json.loads((d/'registre.json').read_bytes()))
  with zipfile.ZipFile(ROOT/'preuves/controle_cwd.zip','w') as z:
   for f in sorted(d.iterdir()):
    if f.is_file():put(z,f.name,f.read_bytes())
   for p in corpus.manifest(d/'rendu'):put(z,'rendu/'+p,(d/'rendu'/p).read_bytes())
  print('Contrôle cwd hors ligne',[(o['status'],o.get('reason') or o['stdout'].strip()) for o in outputs])
if __name__=='__main__':main()
