"""Simulation sans fournisseur. Un préfixe de réponses enregistré est rejoué à l'identique.
Les lectures s'exécutent dans le bac. La seule réponse synthétique clôt la fixture.
"""
from analyse import ROOT,GOAL,projection,encoded,digest,put,read,lines,table,corpus
from isolation import fresh,grant,runbox,in_namespace,prepare_fifo
from campagne import readstream
from pathlib import Path
import tempfile,threading,subprocess,os,shutil,json,zipfile
import guichet

def essai(uid,name,entree,suite,root):
    run=root/name
    run.mkdir()
    d=fresh(uid)
    work=d/'travail'
    os.chown(work,os.getuid(),os.getgid())
    corpus.seed(work);grant(work,uid);initial=corpus.manifest(work)
    exe=ROOT/'bin'/name
    shutil.copyfile(exe,d/'app');(d/'app').chmod(0o555)
    rd,wr=prepare_fifo(d,uid);os.set_blocking(rd,True)
    cr,cw=prepare_fifo(d,uid,'captured');os.set_blocking(cr,True)
    p,pid=runbox(uid,d,['/bin-agent'],controller=True,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    streams=[(os.fdopen(cr,'rb'),'captures.jsonl'),(os.fdopen(rd,'rb'),'direct.jsonl'),(p.stdout,'session.json'),(p.stderr,'stderr.txt')]
    threads=[threading.Thread(target=readstream,args=(s,run/n),daemon=True) for s,n in streams]
    for th in threads:th.start()
    def cassette(model,n,native,dest):
        req=read(dest/f'{n:04}.sdk')
        if req.get('tools') and n<=len(suite):
            return suite[n-1]
        return json.dumps(dict(model=model,done=True,done_reason='stop',message={'role':'assistant','content':'Fin de la simulation locale.'},
                               prompt_eval_count=1,eval_count=1)).encode()
    prior=guichet.mock
    try:
        guichet.mock=cassette
        with in_namespace(pid,lambda:guichet.gateway(run,'deep','fixture','',True)) as server:
            th=threading.Thread(target=server.serve_forever,args=(.05,),daemon=True);th.start()
            params=dict(entree,url='http://127.0.0.1:'+str(server.server_port))
            (run/'entree.json').write_bytes(encoded(params))
            p.stdin.write(encoded(dict(params,ticket='fixture')).decode().replace('\n',' ').encode()+b'\n')
            p.stdin.close()
            try:assert p.wait(timeout=45)==0
            finally:server.shutdown();th.join()
    finally:
        guichet.mock=prior
        if p.poll() is None:p.kill();p.wait()
        os.close(wr);os.close(cw)
        for th in threads:th.join()
        assert initial==corpus.manifest(work)
        shutil.rmtree(d)
    caps=lines(run/'captures.jsonl')
    answer,ev,fr,res,_=projection(read(run/'session.json'))
    assert len(caps)==len(fr) and len(caps)<=len(suite)+1
    loaded=0;hints=[];report=[]
    for i,c in enumerate(caps,1):
        assert c['requestBody'].encode()==(run/f'{i:04}.sdk').read_bytes()==(run/f'{i:04}.request').read_bytes()
        assert c['responseBody'].encode()==(run/f'{i:04}.reply').read_bytes()
        if 'no new observations' in c['requestBody']:hints.append(i)
        if not json.loads(c['requestBody']).get('tools'):report.append(i)
        if i<=len(suite) and c['responseBody'].encode()==suite[i-1]:loaded+=1
        else:assert i==len(caps) and 'Fin de la simulation locale.' in c['responseBody']
    events=b''.join((json.dumps(x,ensure_ascii=False)+'\n').encode() for x in ev)
    diag=json.loads(subprocess.check_output([ROOT/'bin/relire'],input=events))
    assert diag['validation']['decision']=='trdValid'
    (run/'lecture.json').write_bytes(encoded(diag))
    (run/'journal.jsonl').write_bytes(events)
    result=ev[-1]['attributes']
    src=ROOT/('recette' if name=='rapport_deep' else 'agents')/(name+'.nim')
    return dict(agent=name,réponses_rejouées=loaded,tours=len(caps),actions=len(res),rappels=str(hints),sans_outils=str(report),
        méta=len(diag['metacognition']),état=result['status'],code=result.get('code',''),
        source=digest(src.read_bytes()),binaire=digest(exe.read_bytes()))

def main():
    os.umask(0o077)
    with zipfile.ZipFile(ROOT/'echanges/E72.zip') as z:
        entree=json.loads(z.read('entree.json'))
        assert entree['goal']==GOAL
        suite=[json.loads(line)['responseBody'].encode() for line in z.read('captures.jsonl').splitlines()[:8]]
        for x in suite:
            assert all(t['function']['name'] in ['workRead','searchDiscovery'] for t in json.loads(x)['message']['tool_calls'])
    with tempfile.TemporaryDirectory() as td:
        root=Path(td)
        rows=[essai(49300+i,name,entree,suite,root) for i,name in enumerate(('socle_deep','effort_deep','meta_deep','rapport_deep'))]
        with zipfile.ZipFile(ROOT/'preuves/relecture-E72.zip','w') as z:
            for f in sorted(root.rglob('*')):
                if f.is_file():put(z,str(f.relative_to(root)),f.read_bytes())
        (ROOT/'simulation.csv').write_bytes(table(rows))
        for r in rows:print({k:v for k,v in r.items() if k not in ['source','binaire']})
if __name__=='__main__':main()
