"""Un seul plan, aucune continuation pilotée par l'évaluateur."""
import concurrent.futures as cf, json, os, multiprocessing, threading, secrets, traceback, time, fcntl
import corpus,subprocess
from isolation import *
from guichet import RATE,gateway
def readstream(stream,filename):
 with stream,filename.open('xb') as f:
  while True:
   data=os.read(stream.fileno(),65536)
   if not data:break
   f.write(data);f.flush()
def mission(job):
 uid,code,alias,variant,key,dry=job
 dest=STATE/code
 dest.mkdir()
 d=fresh(uid)
 start=time.time()
 work=d/'travail'
 os.chown(work,os.getuid(),os.getgid())
 corpus.seed(work);grant(work,uid)
 put(dest/'initial.json',corpus.manifest(work))
 shutil.copyfile(ROOT/'bin'/variant,d/'app');(d/'app').chmod(0o555)
 r,writer=prepare_fifo(d,uid);os.set_blocking(r,True)
 capture,cwriter=prepare_fifo(d,uid,'captured');os.set_blocking(capture,True)
 p,pid=runbox(uid,d,['/bin-agent'],controller=True,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
 streams=[(os.fdopen(capture,'rb'),'captures.jsonl'),(os.fdopen(r,'rb'),'journal.jsonl'),(p.stdout,'records.jsonl'),(p.stderr,'stderr.txt')]
 threads=[threading.Thread(target=readstream,args=(s,dest/name),daemon=True) for s,name in streams]
 for thread in threads: thread.start()
 ticket=secrets.token_urlsafe(36)
 try:
  server=in_namespace(pid,lambda:gateway(dest,alias,ticket,key,dry))
  with server:
   bg=threading.Thread(target=server.serve_forever,daemon=True);bg.start()
   spec=dict(files=corpus.EDIT,command="test",exe="/usr/bin/python3",args=["-B","-m","unittest","-q","test_public","test_regression"],url='http://127.0.0.1:'+str(server.server_port),ticket=ticket,ollama=alias=='deep',model=RATE[alias][0],
    root='/travail',documents='/travail/'+corpus.DOCS,index='/tmp/etat',sink='/dev/evenements',capture='/dev/echanges',
    mission=(ROOT/'mission.txt').read_text().strip())
   p.stdin.write((json.dumps(spec,ensure_ascii=False)+'\n').encode());p.stdin.close()
   rc=p.wait();end=time.time()
   server.shutdown();bg.join()
 finally:
  if p.poll() is None:p.kill();p.wait()
  os.close(writer);os.close(cwriter)
  for thread in threads:thread.join()
 snapshot(work,dest/'rendu')
 put(dest/'fin.json',dict(run=code,uid=uid,alias=alias,variant=variant,rc=rc,start=start,end=end,simulation=dry))
 # Only our own disposable copy, after all processes exit and the output has been archived.
 shutil.rmtree(d)
 if dry:
  assert rc==0
  trace=[json.loads(line) for line in (dest/'journal.jsonl').read_text().splitlines()]
  rlist=[json.loads(l) for l in (dest/"records.jsonl").read_text().splitlines()]
  assert any(e['kind']=='jekToolCompleted' and 'searchDiscovery' in e['message'] for e in trace)
  assert any('test_date' in r.get('result','') and 'commandId' in r['result'] for r in rlist)
  for name in ('workRead','workCommand'):
   assert any(e['kind']=='jekToolCompleted' and name in e['message'] for e in trace)
  captured=list(map(json.loads,(dest/'captures.jsonl').read_text().splitlines()))
  assert len(captured)==5
  for i,c in enumerate(captured,1):
   assert c['httpCode']==200
   assert c['requestBody'].encode()==(dest/f'{i:04d}.sdk').read_bytes()
   assert c['responseBody'].encode()==(dest/f'{i:04d}.reply').read_bytes()
  initial=json.loads(captured[0]['requestBody'])
  final=initial['messages'][-1]['content']
  assert (spec['mission'] in final)==(variant!='veille')
  assert not any(e['kind']=='jekToolDenied' for e in trace)
  assert 'Ran 7 tests' in (dest/'records.jsonl').read_text()
  assert (dest/'rendu/test_regression.py').read_text().endswith('# local\n')
  assert json.loads((dest/'registre.json').read_text())[1]['state']=='mock'
  assert 'uid='+str(uid) in (dest/'records.jsonl').read_text()
  assert (dest/'journal.jsonl').stat().st_size>1000
  assert any(r.get('status')=='rsCompleted' for r in rlist)
  assert any(r.get('kind')=='srkContextManifest' for r in rlist)
 return code
def plan():
 order=['veille','rappel','relecture']
 return [[(46100+2*g+j,'N'+str(g+1)+str(j+1),alias,order[g] if j==0 else order[(g+2)%3])
          for j,alias in enumerate(['luna','deep'])] for g in range(3)]
def main():
 os.umask(0o077)
 keys=[os.environ.pop(k+'_API_KEY','') for k in ('OPENAI','OLLAMA')]
 STATE.mkdir(mode=0o700,exist_ok=True)
 lock=(STATE/'lock').open('a');fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
 pending=STATE/'engager'
 dry=not pending.exists()
 groups=plan()
 assert sum(RATE[j[2]][-1] for g in groups for j in g)==1770000000
 if dry:
  stamp=str(time.time_ns())
  groups=[[(u+200,'sim-'+stamp+'-'+c,a,v) for u,c,a,v in g] for g in groups]
 else:
  first=list((ROOT.parent/'etat-gazette').glob('[GH]??/registre.json'))
  assert len(first)==32 and len(list((ROOT.parent/'etat-gazette').glob('[GH]??/fin.json')))==32
  second=list((ROOT.parent/'etat-quai').glob('Q??/registre.json'))
  assert len(second)==28 and len(list((ROOT.parent/'etat-quai').glob('Q??/fin.json')))==28
  third=list((ROOT.parent/'etat-balise').glob('B??/registre.json'))
  assert len(third)==12 and len(list((ROOT.parent/'etat-balise').glob('B??/fin.json')))==12
  first+=second+third
  assert sum(e['amount'] for f in first for e in json.loads(f.read_text()))+1770000000<=17500000000
  assert all(keys) and all(not (STATE/j[1]).exists() for g in groups for j in g)
  subprocess.run(['sha256sum','-c','BINAIRES.sha256'], check=True)
  assert pending.read_text().strip()==subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip()
  assert not subprocess.check_output(['git','status','--porcelain'])
  pending.rename(STATE/'engage')
 errors=[]
 def pool():
  return cf.ProcessPoolExecutor(max_workers=2,mp_context=multiprocessing.get_context('spawn'))
 with pool() as luna,pool() as deep:
  tasks=[(deep if j[2]=='deep' else luna).submit(mission,(*j,keys[int(j[2]=='deep')] if not dry else '',dry)) for group in groups for j in group]
  for task in cf.as_completed(tasks):
   try:print(task.result(),'clos',flush=True)
   except Exception as e:
    if dry:traceback.print_exc()
    errors.append(type(e).__name__)
 if errors:raise RuntimeError(','.join(errors))
if __name__=='__main__':main()
