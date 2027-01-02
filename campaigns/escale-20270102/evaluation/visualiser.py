"""Lecteur autonome, sans dépendance JavaScript ni accès réseau."""
from analyse import ROOT,csvdata,read,GOAL,projection,parse
import json,zipfile
def js(v):return json.dumps(v,separators=(',',':'),ensure_ascii=False)
pool=[];index={}
def intern(o):
    k=js(o)
    if k not in index:
        index[k]=len(pool)
        pool.append(o)
    return index[k]
rows={(r['id'],int(r['n'])):r for r in csvdata('contexte.csv')}
stats={(r['id'],int(r['n'])):r for r in csvdata('tours.csv')}
runs={}
for r in csvdata('mesures.csv'):
    code=r['id']
    source='agents/'+r['agent']+'_'+r['modèle']+'.nim'
    info=read(ROOT/'lectures'/(code+'.json'))
    notes=read(ROOT/'notes'/(code+'.json'))
    calls=[];jump={};total=0
    with zipfile.ZipFile(ROOT/'echanges'/(code+'.zip')) as z:
        bodies=list(map(json.loads,z.read('captures.jsonl').splitlines()))
        book=json.loads(z.read('registre.json'))
        _,events,_,results,_=projection(json.loads(z.read('session.json')))
        for i,b in enumerate(book):
            total+=b['amount']
            req=json.loads(bodies[i]['requestBody'])
            raw=parse(bodies[i]['responseBody'])
            if 'The latest read-only results contain no new observations.' in bodies[i]['requestBody']:
                jump.setdefault('hint',i+1)
            msg=[intern(x) for x in req.pop('messages')]
            tools=intern(req.pop('tools',[]))
            receipt=info['receipts'][i]
            actions=[]
            for e in events:
                if e['kind']!='jekToolRequested' or e['parentActionId']!=receipt['actionId']:continue
                a=e['attributes'];name=a['toolName']
                if name=='workEdit':jump.setdefault('edit',i+1)
                if name=='workShell':jump.setdefault('shell',i+1)
                if name=='workCommand' or (name=='workShell' and 'unittest' in a['arguments']):
                    jump.setdefault('test',i+1)
                actions.append(intern(dict(action=e['actionId'],nom=name,arguments=parse(a.get('arguments','')),
                                            résultat=parse(results[e['actionId']]))))
            obs=rows[code,i+1]
            obs.update({k:stats[code,i+1][k] for k in ['spécifications','archivés','externalisés']})
            calls.append(dict(obs=obs,m=msg,t=tools,p=intern(req),raw=raw,b=b,r=receipt,total=total,actions=actions))
    assert sum(len(c['actions']) for c in calls)==int(r['demandes'])
    jump['end']=len(calls)
    runs[code]=dict(s=r,c=calls,src=intern((ROOT/source).read_text()),bilan=notes['rapport'],tests=notes['groups']['contrat'],jump=jump)
data=js(dict(pool=pool,runs=runs,goal=GOAL)).replace('<',r'\u003c')
page=(ROOT/'evaluation/lecteur.html').read_text()
assert page.count('%%DATA%%')==1
count=sum(len(r['c']) for r in runs.values())
(ROOT/'escale.html').write_text(page.replace('%%COUNT%%',str(count)).replace('%%DATA%%',data))
print(len(pool),'éléments distincts',len(data),'caractères')
