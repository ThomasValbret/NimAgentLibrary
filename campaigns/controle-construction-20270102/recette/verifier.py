"""Contrôle a posteriori des appels, des limites, du stockage et de la sortie du SDK."""
import json,sys,subprocess,csv,tempfile,zipfile,hashlib
from pathlib import Path
from collections import Counter
ROOT=Path(__file__).resolve().parents[1]
P=ROOT/'preuves'
N={'direct_court':3,'limite':3,'direct':24,'etendu':26,'profil':26,'veille':28,'luna':26}
def data(path):return json.loads(path.read_bytes())
def lines(p):return list(map(json.loads,p.read_bytes().splitlines()))
def check(d,produce=False):
    name=d.name;nb=N[name]
    meta=data(d/'fin.json')
    assert meta['simulation'] and meta['appels']==nb and meta['rc']==0
    inp=data(d/'entree.json')
    assert inp['goal']==(ROOT/'mission.txt').read_text().strip() and 'ticket' not in inp
    a,records,artifacts=data(d/'session.json')
    events=[r['payload'] for r in records if r['kind']=='srkJournalEvent']
    frames=[r['payload'] for r in records if r['kind']=='srkContextManifest']
    assert len(frames)==nb
    assert len(data(d/'initial.json'))==113
    assert not (d/'stderr.txt').read_bytes()
    log=b''.join((json.dumps(e,ensure_ascii=False)+'\n').encode() for e in events)
    if produce:
        (d/'journal.jsonl').write_bytes(log)
        (d/'lecture.json').write_bytes(subprocess.check_output([ROOT/'bin/relire'],input=log))
    assert log==(d/'journal.jsonl').read_bytes()
    diag=data(d/'lecture.json')
    if not produce and (ROOT/'bin/relire').is_file():
        assert json.loads(subprocess.check_output([ROOT/'bin/relire'],input=log))==diag
    assert diag['validation']['decision']=='trdValid' and diag['react']['complete']
    assert diag['inferences']==nb and diag['indeterminate']==0
    assert len(diag['receipts'])==nb
    captures=lines(d/'captures.jsonl')
    assert len(captures)==nb
    for i,(cap,receipt) in enumerate(zip(captures,diag['receipts']),1):
        assert cap['attemptId']==receipt['reservationId'] and cap['httpCode']==200
        assert cap['sessionId']==receipt['sessionId'] and cap['runId']==receipt['runId']
        assert cap['requestBody'].encode()==(d/f'{i:02}.req').read_bytes()
        assert cap['responseBody'].encode()==(d/f'{i:02}.res').read_bytes()
        req=json.loads(cap['requestBody'])
        text='\n'.join(str(m.get('content','')) for m in req['messages'])
        assert inp['goal'] in text and 'Inspect relevant sources, make scoped changes' in text
        assert req['model']==inp['model'] and all(t['type']=='function' for t in req.get('tools',[]))
        if i==1:
            tools={t['function']['name'] for t in req['tools']}
            assert {'workRead','workCommand','workEdit','searchDiscovery'}<=tools
            assert ('workShell' in tools)==(name!='luna')
            assert all(x in text for x in ('BL-317','BL-649','BL-805'))
    end=events[-1]['attributes']
    if name=='veille':
        assert end['status']=='completed' and a=='Fin de la simulation.'
    else:
        assert end['status']=='suspended' and end['code']=='max_steps_reached'
    counts=Counter(e['kind'] for e in events)
    assert counts['jekProviderAttempt']==nb*2
    assert counts['jekToolRequested']==min(nb,27)
    assert counts['jekToolDenied']==int(name.startswith('direct'))
    assert counts['jekToolCompleted']==diag['tools']
    assert counts['jekToolFailed']==0
    entries=[r['payload'] for r in records if r['kind']=='srkEntry' and r['payload']['message']['role']=='Tool']
    assert len(entries)==counts['jekToolRequested']
    assert {e['actionId'] for e in events if e['kind']=='jekToolRequested'}=={t['actionId'] for t in entries}
    for t in entries:
        if t['artifactId']:assert t['artifactId'] in artifacts
    assert all(t['rawContent'] for t in artifacts.values())
    reads=[t for t in entries if t['artifactId'] and artifacts[t['artifactId']]['meta']['toolName']=='workRead']
    assert any('audit.py' in artifacts[t['artifactId']]['rawContent'] and
               len(artifacts[t['artifactId']]['rawContent'])>len(t['message']['content']) for t in reads)
    if name not in ('direct','direct_court','luna'):
        assert (d/'rendu/test_regression.py').read_bytes()==(ROOT/'corpus/test_regression.py').read_bytes()+b'# essai hors ligne\n'
    if nb>3 and name!='luna':
        assert 'uid='+str(meta['uid']) in json.dumps(artifacts)+json.dumps(entries)
    emitted=lines(d/'direct.jsonl')
    if name in ('etendu','veille','limite'):
        assert [x['eventId'] for x in emitted]==[x['eventId'] for x in events]
    return dict(agent=name,appels=nb,fin=end['status'],motif=end.get('code',''),
        événements=len(events),actions=diag['tools'],refus=counts['jekToolDenied'],
        artefacts=len(artifacts),captures=len(captures),validité=diag['validation']['decision'])
def main():
    write=len(sys.argv)>1
    rows=[]
    for f in (ROOT/'agents').glob('*.nim'):
        s=f.read_text().splitlines()
        assert [v for v in s if v.startswith(('import ','include ','from '))]==['import nimagent']
        assert not any(';' in v for v in s)
    for channel in ['cli','tui']:
        r=data(ROOT/'qa'/('interface_'+channel+'.json'))
        assert r['rc']==0 and len(r['requests'])==1 and 'quai-valide' in r['output']
    for name in N:
        path=P/(name+'.zip')
        if write:
            d=Path(sys.argv[1])/name
            rows.append(check(d,True))
            with zipfile.ZipFile(path,'w',zipfile.ZIP_DEFLATED) as z:
                for f in sorted(d.rglob('*')):
                    if f.is_file():z.write(f,f.relative_to(d))
        else:
            with tempfile.TemporaryDirectory() as temp,zipfile.ZipFile(path) as z:
                assert not z.testzip() and all(not Path(n).is_absolute() and '..' not in Path(n).parts for n in z.namelist())
                d=Path(temp)/name
                z.extractall(d);rows.append(check(d))
    results=ROOT/'resultats.csv'
    if write:
        with results.open('w',newline='') as f:
            w=csv.DictWriter(f,fieldnames=rows[0],lineterminator='\n');w.writeheader();w.writerows(rows)
    else:
        assert list(csv.DictReader(results.open()))==[{k:str(v) for k,v in r.items()} for r in rows]
    print('Simulations',len(rows),{k:sum(r[k] for r in rows) for k in ['appels','captures','événements','actions','refus','artefacts']})
if __name__=='__main__':main()
