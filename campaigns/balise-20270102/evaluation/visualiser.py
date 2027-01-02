"""Construire un lecteur local des échanges après clôture, sans réseau."""
from audit import table,ROOT,read
import json,zipfile
def js(v):return json.dumps(v,separators=(',',':'),ensure_ascii=False)
pool=[];index={}
def intern(o):
    k=js(o)
    if k not in index:
        index[k]=len(pool)
        pool.append(o)
    return index[k]
runs={}
for r in table('mesures'):
    code=r['id']
    source=('native/' if code.startswith('N') else '')+'agents/'+r['agent']+'.nim'
    info=read(ROOT/'lectures'/(code+'.json'))
    notes=read(ROOT/'notes'/(code+'.json'))
    calls=[]
    with zipfile.ZipFile(ROOT/'echanges'/(code+'.zip')) as z:
        native=code.startswith('N')
        bodies=list(map(json.loads,z.read('captures.jsonl').splitlines())) if native else []
        book=json.loads(z.read('registre.json'))
        for i,b in enumerate(book):
            key='%04d'%(i+1)
            req=json.loads(bodies[i]['requestBody'] if native else z.read(key+'.sdk'))
            msg=[intern(x) for x in req.pop('messages')]
            tools=intern(req.pop('tools',[]))
            if b['state']=='ok':
                raw=json.loads(bodies[i]['responseBody'] if native else z.read(key+'.reply'))
            elif native:raw=bodies[i]['responseBody']
            else:raw='Requête refusée par le guichet local. Aucun envoi au fournisseur.'
            calls.append(dict(m=msg,t=tools,p=intern(req),raw=raw,b=b,r=info['receipts'][i]))
    runs[code]=dict(s=r,c=calls,src=intern((ROOT/source).read_text()),bilan=notes['report'],tests=notes['groups']['contrat'])
data=js(dict(pool=pool,runs=runs,goal=(ROOT/'mission.txt').read_text().strip())).replace('<',r'\u003c')
page=(ROOT/'evaluation/lecteur.html').read_text()
assert page.count('%%DATA%%')==1
(ROOT/'balise.html').write_text(page.replace('%%DATA%%',data))
print(len(pool),'éléments distincts',len(data),'caractères')
