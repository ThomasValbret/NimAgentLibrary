"""Expérience causale hors ligne, réalisée après les mesures. Même binaire, réponses fixes."""
import sys,json,zipfile,tempfile,subprocess,hashlib,os
from pathlib import Path
from exporter import put,load_keys,encoded,read,lines,ROOT
sys.path.insert(0,str(ROOT/'native'))
# Lancer ce script seul pour isoler les imports de la série B.
import guichet,campagne
assert Path(guichet.__file__).parent==ROOT/'native'
def offline():
    load_keys(Path(sys.argv[1]))
    binaries=Path(sys.argv[2]) if len(sys.argv)>2 else ROOT/'native'
    binary=binaries/'bin/relecture'
    h=hashlib.sha256(binary.read_bytes()).hexdigest()
    original=h in (ROOT/'native/BINAIRES.sha256').read_text()
    with zipfile.ZipFile(ROOT/'echanges/N12.zip') as z:
        replies=[z.read(f'{i:04}.reply') for i in range(1,17)]
    # Réutiliser la partie de mission qui va de la création de l'UID à la collecte.
    # Les assertions du scénario simulé shell de campagne.py sont propres à ce scénario.
    import inspect,types
    host=inspect.getsource(campagne.mission)
    assert host.count(' if dry:\n  assert rc==0')==1
    setup=host.split(' if dry:\n  assert rc==0')[0]+' assert dry and rc==0\n'
    summary=[]
    with tempfile.TemporaryDirectory() as tmp,zipfile.ZipFile(ROOT/'preuves/temoin.zip','w') as archive:
        base=Path(tmp)
        (base/'bin').mkdir()
        (base/'bin/relecture').symlink_to(binary.resolve())
        (base/'mission.txt').write_bytes((ROOT/'mission.txt').read_bytes())
        dry_host=dict(vars(campagne),ROOT=base,STATE=base)
        exec(setup,dry_host)
        put(archive,'hote.py',setup.encode())
        for j,case in enumerate(['original','sans_artifact','avec_workRead']):
            def fixture(model,n,native,dest):
                assert native
                if n>len(replies):
                    return json.dumps(dict(model=model,message=dict(role='assistant',content='Fin du scénario simulé.'),
                        done=True,done_reason='stop',prompt_eval_count=50,eval_count=30)).encode()
                if n<8 or case=='original':return replies[n-1]
                data=json.loads(replies[n-1]);calls=data['message']['tool_calls']
                assert calls[0]['function']['name']=='artifactRead' and len(calls)==3
                if case=='sans_artifact':
                    calls.pop(0)
                    for i,t in enumerate(calls):t['function']['index']=i
                else:
                    calls[0]['function'].update(name='workRead',arguments=dict(path='audit.py',startLine=1,maxLines=15))
                return json.dumps(data,ensure_ascii=False).encode()
            guichet.mock=fixture
            dry_host['mission']((47350+j,case,'deep','relecture','',True))
            d=base/case
            captures=lines(d/'captures.jsonl')
            log=lines(d/'journal.jsonl')
            book=read(d/'registre.json')
            assert len(book)==len(captures) and all(t['state']=='mock' and t['amount']==0 for t in book)
            assert all(c['responseBody'].encode()==replies[i] for i,c in enumerate(captures[:16 if not j else 7]))
            assert not any(e['kind'] in ('jekToolDenied','jekToolFailed') for e in log)
            end=next(t for t in lines(d/'records.jsonl') if 'status' in t)
            lecture=json.loads(subprocess.check_output([ROOT/'bin/relire'],input=(d/'journal.jsonl').read_bytes()))
            assert lecture['validation']['decision']=='trdValid'
            hints=[i for i,c in enumerate(captures,1) if 'The latest read-only results contain no new observations.' in c['requestBody']]
            stats=dict(simulation=True,cas=case,binaire=h,original=original,appels=len(book),actions=lecture['tools'],
                       indices=hints,meta=len(lecture['metacognition']),etat=end['status'],code=end['code'])
            summary.append(stats)
            print(stats)
            put(archive,case+'/lecture.json',encoded(lecture))
            for p in sorted(d.iterdir()):
                if p.is_file():put(archive,case+'/'+p.name,p.read_bytes())
            assert campagne.corpus.manifest(d/'rendu')==read(d/'initial.json')
        put(archive,'bilan.json',encoded(summary))
        (ROOT/'preuves/temoin.json').write_bytes(encoded(summary))
if __name__=='__main__':offline()
