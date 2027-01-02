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
 corpus.seed(work);grant(work,uid)
 put(dest/'initial.json',corpus.manifest(work))
 shutil.copyfile(ROOT/'bin'/variant,d/'app');(d/'app').chmod(0o555)
 r,writer=prepare_fifo(d,uid);os.set_blocking(r,True)
 p,pid=runbox(uid,d,['/bin-agent'],controller=True,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
 streams=[(os.fdopen(r,'rb'),'journal.jsonl'),(p.stdout,'records.jsonl'),(p.stderr,'stderr.txt')]
 threads=[threading.Thread(target=readstream,args=(s,dest/name),daemon=True) for s,name in streams]
 for thread in threads: thread.start()
 ticket=secrets.token_urlsafe(36)
 try:
  server=in_namespace(pid,lambda:gateway(dest,alias,ticket,key,dry))
  with server:
   bg=threading.Thread(target=server.serve_forever,daemon=True);bg.start()
   spec=dict(url='http://127.0.0.1:'+str(server.server_port),ticket=ticket,ollama=alias in ('mimo','deep'),model=RATE[alias][0],
    root='/travail',documents='/travail/'+corpus.DOCS,index='/tmp/etat',sink='/dev/evenements',
    mission=(ROOT/'mission.txt').read_text().strip())
   p.stdin.write((json.dumps(spec,ensure_ascii=False)+'\n').encode());p.stdin.close()
   rc=p.wait();end=time.time()
   server.shutdown();bg.join()
 finally:
  if p.poll() is None:p.kill();p.wait()
  os.close(writer)
  for thread in threads:thread.join()
 snapshot(work,dest/'rendu')
 put(dest/'fin.json',dict(run=code,uid=uid,alias=alias,variant=variant,rc=rc,start=start,end=end,simulation=dry))
 # Only our own disposable copy, after all processes exit and the output has been archived.
 shutil.rmtree(d)
 if dry:
  assert rc==0
  trace=[json.loads(line) for line in (dest/'journal.jsonl').read_text().splitlines()]
  assert any(e['kind']=='jekToolCompleted' and 'searchDiscovery' in e['message'] for e in trace)
  assert not any(e['kind']=='jekToolDenied' for e in trace)
  rlist=[json.loads(l) for l in (dest/'records.jsonl').read_text().splitlines()]
  assert (dest/'rendu/exercice.txt').read_text()=='local\n'
  assert json.loads((dest/'registre.json').read_text())[1]['state']=='mock'
  assert 'uid='+str(uid) in (dest/'records.jsonl').read_text()
  assert (dest/'journal.jsonl').stat().st_size>1000
  assert any(r.get('status')=='rsCompleted' for r in rlist)
  assert any(r.get('kind')=='srkContextManifest' for r in rlist)
 return code
def plan():
 # Ordre croisé. Un seul essai simultané par modèle.
 rows=[]
 for group in range(4):
  subset=[]
  for j,alias in enumerate(['sol','luna','deep','mimo']):
   variant=['repere','executif'][([0,1,1,0][group]+j)%2]
   subset.append((44600+4*group+j,f'H{group+1}{j+1}',alias,variant))
  rows.append(subset)
 return rows
def main():
 os.umask(0o077)
 keys=[os.environ.pop(k+'_API_KEY','') for k in ('OPENAI','OLLAMA')]
 STATE.mkdir(mode=0o700,exist_ok=True)
 lock=(STATE/'lock').open('a');fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
 pending=STATE/'engager-h'
 dry=not pending.exists()
 groups=plan()
 assert sum(RATE[j[2]][-1] for g in groups for j in g)==15400000000
 if dry:
  stamp=str(time.time_ns())
  groups=[[(44500+i,'sim-'+stamp+'-'+a,a,v) for i,(_,_,a,v) in enumerate(groups[0])]]
 else:
  first=list(STATE.glob('G??/registre.json'))
  assert len(first)==16 and len(list(STATE.glob('G??/fin.json')))==16
  assert sum(e['amount'] for f in first for e in json.loads(f.read_text()))+15400000000<=17500000000
  assert all(keys) and all(not (STATE/j[1]).exists() for g in groups for j in g)
  subprocess.run(['sha256sum','-c','BINAIRES.sha256'], check=True)
  assert pending.read_text().strip()==subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip()
  assert not subprocess.check_output(['git','status','--porcelain'])
  pending.rename(STATE/'engage-h')
 errors=[]
 with cf.ProcessPoolExecutor(max_workers=4,mp_context=multiprocessing.get_context('spawn')) as pool:
  for group in groups:
   tasks=[pool.submit(mission,(*j,keys[int(j[2] in ('deep','mimo'))] if not dry else '',dry)) for j in group]
   for task in cf.as_completed(tasks):
    try:print(task.result(),'clos',flush=True)
    except Exception as e:
     if dry:traceback.print_exc()
     errors.append(type(e).__name__)
 if errors:raise RuntimeError(','.join(errors))
if __name__=='__main__':main()
