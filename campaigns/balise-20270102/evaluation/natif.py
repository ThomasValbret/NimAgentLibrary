"""Série N. Extraire les échanges enregistrés par le SDK, vérifier les empreintes et rejouer les notes."""
import json, tempfile, shutil, sys, zipfile, csv
from pathlib import Path
from exporter import ROOT,load_keys,export_cell,extras,read,lines,encoded,digest,GOAL
from mesurer import one,save,sha
from verifier import TOOLS
from native.campagne import plan
import corpus

def extract(d,writing):
    records=lines(d/'captures.jsonl')
    ledger=read(d/'registre.json')
    assert len(records)==len(ledger)>0
    def output(n,suf,b):
        path=d/f'{n:04}.{suf}'
        if writing:
            assert not path.exists()
            path.write_bytes(b)
        else:
            assert path.read_bytes()==b
    for i,(cap,row) in enumerate(zip(records,ledger),1):
        assert cap['outcome']=='sent' and row['n']==i
        original=cap['requestBody'].encode()
        response=cap['responseBody'].encode()
        assert digest(original)==row['source']
        output(i,'sdk',original)
        req=json.loads(original)
        assert all(t['type']=='function' and t['function']['name'] in TOOLS for t in req.get('tools',[]))
        if row['state']=='cost':
            assert cap['httpCode']==400 and row['amount']==0 and 'q' not in row
            assert not (d/f'{i:04}.request').exists()
            continue
        assert row['state']=='ok' and cap['httpCode']==row['http']==200
        assert req['model']==row['served']
        if 'options' in req:
            assert req['think'] is False
            req['options']['num_predict']=row['limit']
        else:
            assert req['reasoning_effort']=='none'
            req['max_completion_tokens']=row['limit']
        sent=json.dumps(req,ensure_ascii=False,separators=(',',':')).encode()
        assert digest(sent)==row['q'] and digest(response)==row['r']
        output(i,'request',sent)
        output(i,'response',response)
        output(i,'reply',response)

def check(state,base,writing):
    target=ROOT/'echanges'
    source=ROOT/'native'
    result=[];tools=[];turns=[];evidence=[]
    if not writing:
        refs={item['id']:item for item in read(target/'index-N.json')}
        assert len(refs)==6
        with zipfile.ZipFile(target/'repetitions-N.zip') as z:
            assert not z.testzip()
            sims=[n[:-8] for n in z.namelist() if n.startswith('sim-') and n.endswith('/fin.json')]
            assert len(sims)==6
            for path in sims:
                caps=z.read(path+'captures.jsonl').splitlines()
                assert len(caps)==5 and json.loads(z.read(path+'fin.json'))['simulation']
                for i,c in enumerate(map(json.loads,caps),1):
                    assert c['requestBody'].encode()==z.read(path+f'{i:04}.sdk')
                    assert c['responseBody'].encode()==z.read(path+f'{i:04}.reply')
    dest=ROOT if writing else base
    (dest/'notes').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        corpus.seed(Path(tmp));initial=corpus.manifest(Path(tmp))
    for uid,code,alias,variant in sum(plan(),[]):
        d=base/code
        if writing:
            shutil.copytree(state/code,d,ignore=shutil.ignore_patterns('.git','__pycache__','*.pyc'))
        else:
            p=target/(code+'.zip')
            ref=refs[code]
            assert sha(p)==ref['sha256_archive'] and sha(p.with_suffix('.txt'))==ref['sha256_lecture']
            assert ref['goal_sha256']==digest(GOAL.encode())
            assert ref['agent_sha256']==sha(source/'agents'/(variant+'.nim'))
            assert ref['agent']==variant and ref['modele']==alias and not ref['transformations']
            with zipfile.ZipFile(p) as z:
                assert len(z.namelist())==len(set(z.namelist())) and not z.testzip()
                assert all(not Path(n).is_absolute() and '..' not in Path(n).parts for n in z.namelist())
                z.extractall(d)
            assert read(d/'evaluation.json')==read(ROOT/'notes'/(code+'.json'))
            assert ref['appels']==len(lines(d/'captures.jsonl')) and ref['evenements']==len(lines(d/'journal.jsonl'))
        assert uid==read(d/'fin.json')['uid']
        extract(d,writing)
        r,a,t=one(d,dest,initial)
        assert r['modèle']==alias and r['agent']==variant
        result.append(r);tools.extend(a);turns.extend(t)
        if writing:evidence.append(export_cell(base,d,target,source))
    for file,items in [('mesures-N.csv',result),('actions-N.csv',tools),('tours-N.csv',turns)]:
        save(dest/file,items)
        if not writing:assert sha(dest/file)==sha(ROOT/file)
    if writing:
        extras(state,target,'run-20270102T064507-5c366972804835e4','balise-native','repetitions-N.zip')
        (target/'index-N.json').write_bytes(encoded(evidence))
    print(len(result),'essais N',len(turns),'appels facturés',len(tools),'outils',round(sum(x['usd'] for x in result),9),'USD')
if __name__=='__main__':
    with tempfile.TemporaryDirectory() as tmp:
        if len(sys.argv)>1:
            state=Path(sys.argv[1])
            load_keys(Path(sys.argv[2]))
            assert len(list(state.glob('N??/fin.json')))==6
            check(state,Path(tmp),True)
        else:
            check(None,Path(tmp),False)
