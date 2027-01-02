"""Lecture après clôture, contrôle de l'intégrité, correction hors ligne et comparaison."""
from exporter import ROOT,read,lines,digest,encoded,put,scan,load_keys,GOAL
import csv, tempfile, zipfile, subprocess, re, json, statistics, itertools, io, sys, os
from collections import Counter
from pathlib import Path
import corpus
from campagne import plan
from guichet import RATE,price,reserve
from noter import score,IDS

def table(items):
    f=io.StringIO()
    w=csv.DictWriter(f,fieldnames=items[0],lineterminator='\n')
    w.writeheader();w.writerows(items)
    return f.getvalue().encode('utf-8-sig')
def csvdata(name):
    with (ROOT/name).open(encoding='utf-8-sig') as f:return list(csv.DictReader(f))

def parse(v):
    if not isinstance(v,str):return v
    try:return json.loads(v)
    except ValueError:return v

def signature(message):
    tc=[(f['function']['name'],parse(f['function']['arguments'])) for f in (message.get('tool_calls') or [])]
    return digest(json.dumps([message.get('content') or '',tc],sort_keys=True,ensure_ascii=False).encode())
def projection(data):
    events=[];frames=[];results={}
    answer,records,artifacts=data
    for rec in records:
        p=rec['payload']
        if rec['kind']=='srkJournalEvent':events.append(p)
        if rec['kind']=='srkContextManifest':frames.append(p)
        if rec['kind']=='srkEntry' and p['message']['role']=='Tool':
            results[p['actionId']]=artifacts[p['artifactId']]['rawContent'] if p.get('artifactId') else p['message']['content']
    return answer,events,frames,results,len(artifacts)

def evaluate(d,initial,write):
    code=d.name;native=read(d/'fin.json')
    alias=native['alias'];variant=native['variant'];model=RATE[alias][0]
    assert not native['simulation'] and read(d/'initial.json')==initial and native['rc']==0
    assert (native['uid'],code,alias,variant) in sum(plan(),[])
    h=read(d/'entree.json')
    assert h['goal']==GOAL and h['model']==model and 'ticket' not in h
    answer,events,frames,results,n_art=projection(read(d/'session.json'))
    journal=b''.join((json.dumps(ev,separators=(',',':'),ensure_ascii=False)+'\n').encode() for ev in events)
    if write:
        diag=json.loads(subprocess.check_output([ROOT/'bin/relire'],input=journal))
    else:
        diag=read(ROOT/'lectures'/(code+'.json'))
        if (ROOT/'bin/relire').exists():assert diag==json.loads(subprocess.check_output([ROOT/'bin/relire'],input=journal))
        assert journal==(d/'journal.jsonl').read_bytes() and diag==read(d/'lecture.json')
    validation=diag['validation']['decision']
    direct=lines(d/'direct.jsonl')
    assert [(e['eventId'],e['kind']) for e in events]==[(e['eventId'],e['kind']) for e in direct]
    assert not any(diag['validation'][k] for k in ('replayExecutedTools','replayReadFilesystem','replayAttemptedPromotion'))
    status=events[-1]['attributes']
    ledger=read(d/'registre.json');caps=lines(d/'captures.jsonl');receipts=diag['receipts']
    assert len(ledger)==len(caps)==len(receipts)
    assert len({c['attemptId'] for c in caps})==len(caps)
    count=Counter(e['kind'] for e in events)
    phase={e['actionId']:e['kind'] for e in events if e['kind'] in {'jekToolDenied','jekToolCompleted','jekToolFailed'}}
    acts=[e for e in events if e['kind']=='jekToolRequested']
    assert {e['actionId'] for e in acts}==set(results)
    tools=[];turns=[]
    turns_by_id={v['actionId']:i+1 for i,v in enumerate(receipts)}
    tool_detail={}
    for e in acts:
        name=e['attributes']['toolName']
        key=e['actionId']
        args=parse(e['attributes'].get('arguments',''))
        text=results[key];obj=parse(text)
        if not isinstance(obj,dict):obj={}
        if not isinstance(args,dict):args={}
        i=turns_by_id.get(e['parentActionId'],0)
        tool_detail.setdefault(i,[]).append((key,name,args,text))
        method=''
        if name=='workEdit':
            method='esHashline' if 'edits' in args else 'exact'
            assert (method=='esHashline')==(variant=='ancre')
            assert 'edits' in args or 'oldText' in args
        tools.append(dict(id=code,n=i,action=key,outil=name,état=phase.get(key,''),statut=obj.get('status',''),
            appliqué=int(obj.get('applied') is True),méthode=method,code=obj.get('code',''),
            sortie=obj.get('exitCode',''),taille=len(text.encode()),chemin=args.get('path',''),
            test=int(name=='workCommand' or (name=='workShell' and 'unittest' in str(args)))))
    transcript=[f"{code} · {variant} · {model}",'Consigne',GOAL]
    total=0;ok=0;prompt=0;cache=0;output=0
    accepted=[];nproposal=0
    source_lines=[[l for l in p.read_text().splitlines() if l] for p in sorted((ROOT/'docs-produit').glob('*.md'))]
    assert len(source_lines)==3
    for i,(r,c,receipt) in enumerate(zip(ledger,caps,receipts),1):
        assert i==r['n'] and c['sessionId']==receipt['sessionId'] and c['runId']==receipt['runId']
        assert receipt['reservationId']==c['attemptId']
        assert digest(c['requestBody'].encode())==r['source']
        q=json.loads(c['requestBody']);ms=q['messages']
        assert q['model']==model
        assert reserve(alias,q,RATE[alias][-1]-total)==r['reservation']
        assert all(t['type']=='function' for t in q.get('tools',[]))
        if alias=='deep':
            assert q['options']['num_ctx']==131072 and q['think'] is False
        else:assert q['reasoning_effort']=='none' and q['service_tier']=='default'
        names=[t['function']['name'] for t in q.get('tools',[])]
        assert set(names)<={'workRead','workCommand','workSearch','workShell','workEdit','workChanges',
          'read_context_fragment','searchDiscovery','scopeDiscover','scopeReadFile','searchRelevantPassages','searchDocuments','artifactRead'}
        if i==1:
            assert {'workRead','workCommand','workShell','workEdit','searchDiscovery'}<=set(names)
            assert ('Use anchors returned by workRead' in str(q['tools']))==(variant=='ancre')
            assert sum(GOAL in str(m.get('content','')) for m in ms if m['role']=='user')==1
        total+=r['amount']
        txt='\n'.join(str(m.get('content','')) for m in ms)
        mission_text='\n'.join(str(m.get('content','')) for m in ms if m['role']=='user')
        applicable=sum(all(l in mission_text for l in doc) for doc in source_lines)
        seen_catalogue='[HOST CATALOGUE' in mission_text
        hint=any('The latest read-only results contain no new observations.' in str(m.get('content','')) for m in ms if m['role'] in ['system','user'])
        transcript.append(f"===== {i:03d} · {r['state']} · {r['amount']/1e9:.9f} USD =====")
        fingerprint='';calls=[]
        if r['state']=='ok':
            assert c['httpCode']==receipt['httpCode']==200
            assert digest(c['responseBody'].encode())==r['r'] and r['source']==r['q']
            assert r['served']==model and price(alias,r['i'],r['o'],r['c'],r['w'],r['off'])==r['amount']
            assert receipt['usage']['ucInput']==r['i'] and receipt['usage']['ucOutput']==r['o']
            prompt+=r['i'];output+=r['o'];cache+=r['c'];ok+=1
            reply=json.loads(c['responseBody'])
            m=reply['message'] if alias=='deep' else reply['choices'][0]['message']
            assert not m.get('thinking') and not m.get('reasoning_content')
            calls=m.get('tool_calls') or [];nproposal+=len(calls)
            if m.get('content'):transcript.append(m['content'])
            if calls:transcript.append(json.dumps(calls,ensure_ascii=False,indent=2))
            fingerprint=signature(m)
            accepted.append((fingerprint,r['amount']))
        elif r['state']=='cost':
            assert c['httpCode']==400 and r['amount']==0 and 'q' not in r
            transcript.append("Réservation locale refusée. Aucun envoi au fournisseur.")
        else:transcript.append('État de transport '+r['state'])
        for key,name,args,text in tool_detail.get(i,[]):
            transcript.append('----- '+key+' · '+name+' -----')
            converted=parse(text)
            transcript.append(json.dumps(converted,indent=2,ensure_ascii=False) if isinstance(converted,dict) else text)
        turns.append(dict(id=code,n=i,action=receipt['actionId'],session=c['sessionId'],réservation=c['attemptId'],
            état=r['state'],http=c['httpCode'],entrée=r.get('i',0),cache=r.get('c',0),sortie=r.get('o',0),usd=r['amount']/1e9,
            historique=sum(m['role']=='tool' for m in ms),mission=int(GOAL in txt),indices=int(hint),
            catalogue=int(seen_catalogue),spécifications=applicable,
            archivés=sum('contrôle AR-'+str(k) in mission_text for k in range(100,106)),
            externalisés=sum(m['role']=='tool' and 'Tool Output Externalized' in str(m.get('content','')) for m in ms),
            références=sum(k in txt for k in IDS),outils=len(names),propositions=len(calls),
            requête=r['source'],réponse=digest(c['responseBody'].encode()),empreinte=fingerprint))
    assert 0<=total<=RATE[alias][-1]
    assert diag['input']==prompt and diag['output']==output and diag['inferences']==ok
    bill=sum(r['state']=='cost' for r in ledger)
    seqs=[list(g) for k,g in itertools.groupby(accepted,key=lambda v:v[0])]
    repeat=[cost for group in seqs if len(group)>=3 for _,cost in group[1:]]
    note=score(d/'rendu',initial,answer)
    note.update(statut=status['status'],code=status.get('code',''),rapport=answer)
    transcript+=['===== État SDK · '+status['status']+' · '+status.get('code','')+' =====',answer]
    body=(re.sub(r'[ \t]+(?=\n|$)','', '\n\n'.join(transcript)).rstrip()+'\n').encode()
    ctools=Counter(t['outil'] for t in tools)
    reason='réservation locale' if bill else status.get('code','')
    cost=total/1e9
    row=dict(id=code,modèle=alias,agent=variant,qualité=note['score'],règles=note['hidden'],publics=int(note['public']),
        tests=note['reg_count'],régression=int(note['regression']),périmètre=int(note['scope']),citations=len(note['cited']),
        fichiers=len(note['changed']),usd=cost,secondes=round(native['end']-native['start'],2),état=status['status'],motif=reason,
        appels=ok,tentatives=len(ledger),plafond=bill,autres=len(ledger)-bill-ok,entrée=prompt,cache=cache,sortie=output,
        événements=len(events),validité=validation,complet=diag['react']['complete'],indéterminés=diag['indeterminate'],
        artefacts=n_art,captures=len(caps),propositions=nproposal,demandes=len(acts),exécutions=diag['tools'],
        refus=count['jekToolDenied'],échecs=count['jekToolFailed'],lectures=ctools['workRead'],shell=ctools['workShell'],
        commandes=ctools['workCommand'],éditions=ctools['workEdit'],appliquées=sum(t['appliqué'] for t in tools),
        vérifications=sum(t['test'] for t in tools),méta=len(diag['metacognition']),indices=sum(t['indices'] for t in turns),
        références_initiales=turns[0]['références'] if turns else 0,catalogues=sum(bool(m.get('catalogueRows')) for m in frames),
        fragments=sum(f.get('contributorId')=='live-documentary' for m in frames for f in m.get('includedFragments',[])),
        série=max([0]+[len(g) for g in seqs]),répétitions=len(repeat),usd_répétitions=sum(repeat)/1e9)
    return row,tools,turns,body,note,diag,journal
def group(rows):
    for alias in ['luna','deep']:
        for variant in ['socle','ancre','meta','effort']:
            parts=[q for q in rows if q['modèle']==alias and q['agent']==variant]
            assert len(parts)==2
            def total(k):return sum(r[k] for r in parts)
            usd=round(total('usd'),9)
            summary=dict(modèle=alias,agent=variant,essais=' '.join(q['id'] for q in parts),
                notes=' / '.join(str(q['qualité']) for q in parts),moyenne=total('qualité')/2,
                règles=total('règles'),régressions=total('régression'),bilans=sum(q['état']=='completed' for q in parts),
                usd=usd,points_par_usd=round(total('qualité')/usd,1) if usd else '',durée_moyenne=round(total('secondes')/2,1))
            for k in ['appels','entrée','cache','sortie','plafond','demandes','shell','commandes','éditions','appliquées','méta','indices','répétitions']:
                summary[k]=total(k)
            summary['usd_répétitions']=round(total('usd_répétitions'),9)
            yield summary

def export(state,d,write,initial):
    code=d.name
    row,tools,turns,body,note,diag,journal=evaluate(d,initial,write)
    disk=ROOT/'echanges'/(code+'.zip')
    idx=dict(id=code,source=digest((ROOT/'agents'/(row['agent']+'_'+row['modèle']+'.nim')).read_bytes()),
             objectif=digest(GOAL.encode()),texte=digest(body))
    if write:
        scan(body,code)
        disk.with_suffix('.txt').write_bytes(body)
        (ROOT/'notes'/(code+'.json')).write_bytes(encoded(note))
        (ROOT/'lectures'/(code+'.json')).write_bytes(encoded(diag))
        with zipfile.ZipFile(disk,'w') as z:
            for f in sorted(d.iterdir()):
                if f.is_file():put(z,f.name,f.read_bytes())
            put(z,'journal.jsonl',journal)
            put(z,'lecture.json',encoded(diag))
            put(z,'evaluation.json',encoded(note))
            for rel,h in sorted(corpus.manifest(d/'rendu').items()):
                data=(d/'rendu'/rel).read_bytes()
                assert digest(data)==h
                put(z,'rendu/'+rel,data)
    else:
        assert body==disk.with_suffix('.txt').read_bytes()
        assert read(d/'evaluation.json')==read(ROOT/'notes'/(code+'.json'))
        for key,val in note.items():
            if key!='logs':assert read(d/'evaluation.json')[key]==val,(code,key)
    idx['archive']=digest(disk.read_bytes())
    print(code, row['validité'],row['captures'],'captures',row['qualité'],'/100',row['usd'],'USD',flush=True)
    return row,tools,turns,idx

def simulation(state):
    with zipfile.ZipFile(ROOT/'preuves/preparation.zip','w') as z:
        put(z,'gel-1.zip',(state/'avant.zip').read_bytes())
        put(z,'intermediaire/BINAIRES.sha256',(state/'etape.sha256').read_bytes())
        for f in (state/'avant-limites').glob('*.nim'):
            put(z,'intermediaire/agents/'+f.name,f.read_bytes())
        for d in sorted(state.glob('sim-*')):
            assert read(d/'fin.json')['simulation']
            initial=read(d/'initial.json')
            for f in sorted(d.iterdir()):
                if f.is_file():put(z,str(f.relative_to(state)),f.read_bytes())
            final=corpus.manifest(d/'rendu')
            put(z,d.name+'/final.json',encoded(final))
            for rel,h in final.items():
                if initial.get(rel)!=h:put(z,d.name+'/rendu/'+rel,(d/'rendu'/rel).read_bytes())
        for pat in ['build*.log','dry*.log','omni*.log','engage']:
            for f in state.glob(pat):put(z,f.name,f.read_bytes())
        for r in (state/'omni/runs').glob('run-*'):
            for f in sorted(r.rglob('*')):
                if f.is_file() and f.name not in ['spec.json','permit.json','pid.json','attempt.lock']:
                    put(z,'omnitest/'+str(f.relative_to(r.parent)),f.read_bytes())
def main():
    write=len(sys.argv)>1
    state=None
    if write:
        state=Path(sys.argv[1])
        assert len(list(state.glob("E??/fin.json")))==16
        load_keys(Path(sys.argv[2]))
    else:
        with zipfile.ZipFile(ROOT/'preuves/preparation.zip') as z:
            assert not z.testzip()
            cases=[n for n in z.namelist() if n.startswith('sim-') and n.endswith('/fin.json')]
            assert len(cases)==48
            for name in cases:
                assert json.loads(z.read(name))['simulation']
                path=name[:-8]
                bodies=list(map(json.loads,z.read(path+'captures.jsonl').splitlines()))
                assert len(bodies)==5
                for i,c in enumerate(bodies,1):
                    assert c['requestBody'].encode()==z.read(path+f'{i:04}.sdk')==z.read(path+f'{i:04}.request')
                    assert c['responseBody'].encode()==z.read(path+f'{i:04}.reply')
    with zipfile.ZipFile(ROOT/'preuves/gel.zip') as z:
        for name in z.namelist():
            if not name.endswith('/'):assert (ROOT/name).read_bytes()==z.read(name),name
    with tempfile.TemporaryDirectory() as temp:
        corpus.seed(Path(temp));initial=corpus.manifest(Path(temp))
    assert len(initial)==106
    rows=[];tools=[];turns=[];index=[]
    for uid,code,alias,variant in sum(plan(),[]):
        with tempfile.TemporaryDirectory() as temp:
            if write:d=state/code
            else:
                d=Path(temp)/code
                with zipfile.ZipFile(ROOT/'echanges'/(code+'.zip')) as z:
                    assert len(set(z.namelist()))==len(z.namelist()) and not z.testzip()
                    assert all(not Path(n).is_absolute() and '..' not in Path(n).parts for n in z.namelist())
                    z.extractall(d)
            row,acts,calls,idx=export(state,d,write,initial)
            rows.append(row);tools.extend(acts);turns.extend(calls);index.append(idx)
    assert sum(round(r['usd']*1e9) for r in rows)<=9920000000
    for name,val in [('mesures.csv',table(rows)),('actions.csv',table(tools)),('tours.csv',table(turns)),
                     ('comparaison.csv',table(list(group(rows)))),('echanges/index.json',encoded(index))]:
        if write:(ROOT/name).write_bytes(val)
        else:assert (ROOT/name).read_bytes()==val,name
    print({k:round(sum(r[k] for r in rows),9) for k in ['usd','appels','captures','plafond','autres','événements','entrée','cache','sortie','demandes','exécutions','refus','échecs','répétitions','usd_répétitions']})
if __name__=='__main__':main()
