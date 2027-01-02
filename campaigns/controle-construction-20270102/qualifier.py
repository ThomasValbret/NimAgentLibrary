"""Exécution isolée de binaires compilés. Aucun accès à une clé ou à un réseau externe."""
import os,subprocess,secrets,threading,sys,shutil,json
from isolation import *
from simulateur import fixture
import corpus
GOAL=(ROOT/'mission.txt').read_text().strip()
def drain(fd,path):
    with os.fdopen(fd,'rb') as src,path.open('wb') as out:
        shutil.copyfileobj(src,out)
def run(dest,uid,name):
    folder=dest/name
    folder.mkdir()
    d=fresh(uid)
    root=d/'travail'
    os.chown(root,os.getuid(),os.getgid())
    corpus.seed(root);grant(root,uid)
    initial=corpus.manifest(root);put(folder/'initial.json',initial)
    shutil.copyfile(ROOT/'bin'/name,d/'app');(d/'app').chmod(0o555)
    streams=[]
    for fifo,f in [('pipe','direct.jsonl'),('captured','captures.jsonl')]:
        r,w=prepare_fifo(d,uid,fifo);os.set_blocking(r,True)
        t=threading.Thread(target=drain,args=(r,folder/f),daemon=True);t.start()
        streams.append((w,t))
    p,pid=runbox(uid,d,['/bin-agent'],controller=True,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    ticket=secrets.token_urlsafe(36)
    try:
        native=not name.startswith('luna')
        server=in_namespace(pid,lambda:fixture(folder,ticket,native))
        with server:
            bg=threading.Thread(target=server.serve_forever,daemon=True); bg.start()
            params=dict(url='http://127.0.0.1:'+str(server.server_port),ticket=ticket,
                        model='deepseek-v4-pro:0813' if native else 'gpt-6-luna',
                        docs='/travail/'+corpus.DOCS,files=corpus.EDIT,goal=GOAL,exe='/usr/bin/python3',args=['-B','-m','unittest','-q','test_public','test_regression'])
            put(folder/'entree.json',{k:v for k,v in params.items() if k!='ticket'})
            out,err=p.communicate((json.dumps(params,ensure_ascii=False)+'\n').encode(),timeout=100)
            assert ticket.encode() not in out+err
            console,sep,session=out.rstrip(b'\n').rpartition(b'\n')
            (folder/'console.txt').write_bytes(console+sep)
            (folder/'session.json').write_bytes(session+b'\n');(folder/'stderr.txt').write_bytes(err)
            server.shutdown();bg.join()
    finally:
        if p.poll() is None:p.kill();p.wait()
        for w,t in streams:os.close(w);t.join()
    final=corpus.manifest(root);put(folder/'final.json',final)
    for f,h in final.items():
        if h!=initial.get(f):
            target=folder/'rendu'/f;target.parent.mkdir(parents=True,exist_ok=True)
            shutil.copyfile(root/f,target)
    shutil.rmtree(d)
    put(folder/'fin.json',dict(simulation=True,uid=uid,rc=p.returncode,appels=server.count))
    assert p.returncode==0,(name,p.returncode)
    print(name,server.count,'tours simulés')
if __name__=='__main__':
    dest=STATE/str(time.time_ns())
    dest.mkdir(parents=True)
    print(dest.name,flush=True)
    for i,name in enumerate(sys.argv[1:]):run(dest,47610+i,name)
