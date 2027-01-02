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
 shutil.copyfile(ROOT/'bin'/(variant+'_'+alias),d/'app');(d/'app').chmod(0o555)
 r,writer=prepare_fifo(d,uid);os.set_blocking(r,True)
 capture,cwriter=prepare_fifo(d,uid,'captured');os.set_blocking(capture,True)
 p,pid=runbox(uid,d,['/bin-agent'],controller=True,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
 streams=[(os.fdopen(capture,'rb'),'captures.jsonl'),(os.fdopen(r,'rb'),'direct.jsonl'),(p.stdout,'session.json'),(p.stderr,'stderr.txt')]
 threads=[threading.Thread(target=readstream,args=(s,dest/name),daemon=True) for s,name in streams]
 for thread in threads: thread.start()
 ticket=secrets.token_urlsafe(36)
 try:
  server=in_namespace(pid,lambda:gateway(dest,alias,ticket,key,dry))
  with server:
   bg=threading.Thread(target=server.serve_forever,daemon=True);bg.start()
   spec=dict(files=corpus.EDIT,exe="/usr/bin/python3",args=["-B","-m","unittest","-q","test_public","test_ajouts"],
    url='http://127.0.0.1:'+str(server.server_port),ticket=ticket,model=RATE[alias][0],docs='/travail/'+corpus.DOCS,
    goal=(ROOT/'mission.txt').read_text().strip())
   put(dest/'entree.json',{k:v for k,v in spec.items() if k!='ticket'})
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
  final,records,artifacts=json.loads((dest/'session.json').read_bytes())
  events=[e['payload'] for e in records if e['kind']=='srkJournalEvent']
  assert events[-1]['attributes']['status']=='completed'
  assert sum(e['kind']=='jekToolCompleted' for e in events)==4
  assert sum(e['kind']=='jekProviderAttempt' for e in events)==10
  assert (dest/'rendu/test_ajouts.py').read_text().endswith('# local\n')
  assert 'uid='+str(uid) in json.dumps(artifacts)+json.dumps(records)
  assert len((dest/'direct.jsonl').read_bytes().splitlines())==len(events)
  caps=list(map(json.loads,(dest/'captures.jsonl').read_bytes().splitlines()))
  assert len(caps)==5
  for i,c in enumerate(caps,1):
   assert c['httpCode']==200
   assert c['requestBody'].encode()==(dest/f'{i:04d}.sdk').read_bytes()==(dest/f'{i:04d}.request').read_bytes()
   assert c['responseBody'].encode()==(dest/f'{i:04d}.reply').read_bytes()
  q=json.loads(caps[0]['requestBody'])
  assert any(spec['goal'] in m['content'] for m in q['messages'] if m['role']=='user')
  assert all(t['type']=='function' for t in q['tools'])
 return code
def plan():
 # Chaque profil intervient une fois par modèle dans chaque bloc de quatre.
 order=['socle','ancre','meta','effort','effort','meta','ancre','socle']
 return [[(48700+2*g+j,'E'+str(g+1)+str(j+1),alias,order[g] if j==0 else order[(g//4)*4+(g+2)%4])
          for j,alias in enumerate(['luna','deep'])] for g in range(8)]
def main():
 os.umask(0o077)
 keys=[os.environ.pop(k+'_API_KEY','') for k in ('OPENAI','OLLAMA')]
 STATE.mkdir(mode=0o700,exist_ok=True)
 lock=(STATE/'lock').open('a');fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
 pending=STATE/'engager'
 dry=not pending.exists()
 groups=plan()
 assert sum(RATE[j[2]][-1] for g in groups for j in g)==9920000000
 if dry:
  stamp=str(time.time_ns())
  groups=[[(u+200,'sim-'+stamp+'-'+c,a,v) for u,c,a,v in g] for g in groups]
 else:
  assert sum(RATE[j[2]][-1] for g in groups for j in g)<=10000000000
  assert not list(STATE.glob("E??"))
  subprocess.run(['sha256sum','-c','SOURCES.sha256'], check=True)
  assert all(keys) and all(not (STATE/j[1]).exists() for g in groups for j in g)
  subprocess.run(['sha256sum','-c','BINAIRES.sha256'], check=True)
  assert pending.read_text().strip()==subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip()
  assert not subprocess.check_output(['git','status','--porcelain'])
  if (STATE/'engage').exists():raise RuntimeError('Déjà engagé')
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
