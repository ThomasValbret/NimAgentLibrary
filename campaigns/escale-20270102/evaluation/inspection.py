"""Vérifier après clôture les observations du rapport, sans appel au fournisseur."""
from analyse import ROOT,projection,digest,table,parse,read,csvdata,reserve,RATE
import json,zipfile
from collections import Counter
import itertools

M=csvdata('mesures.csv')
T=csvdata('tours.csv')
A=csvdata('actions.csv')
mod=[];hist=[]
for r in M:
    k=r['id']
    with zipfile.ZipFile(ROOT/'echanges'/(k+'.zip')) as z:
        a,ev,f,res,_=projection(json.loads(z.read('session.json')))
        b=json.loads(z.read('registre.json'))
        caps=list(map(json.loads,z.read('captures.jsonl').splitlines()))
        assert not json.loads(z.read('fin.json'))['simulation']
    tours=[v for v in T if v['id']==k]
    acts=[v for v in A if v['id']==k]
    assert len(b)==len(caps)==len(tours)==len(f)
    assert all(int(x['n'])>0 for x in acts)
    assert int(r['demandes'])==int(r['propositions'])==len(acts)
    no_progress=sum(e['attributes'].get('reason')=='read_no_progress' for e in ev)
    keys=[];status=Counter()
    for i,(cap,m,t,reg) in enumerate(zip(caps,f,tours,b),1):
        q=json.loads(cap['requestBody'])
        cat=m['catalogueLayout']
        assert (cat['status']=='admitted')==bool(int(t['catalogue']))
        assert int(t['mission'])==1 and int(t['spécifications'])==3
        assert int(t['archivés'])==5
        assert (m['cognition'] is not None)==(r['agent']=='meta')
        before=sum(x['amount'] for x in b[:i-1])
        need=reserve(r['modèle'],q,10**11)
        capleft=RATE[r['modèle']][-1]-before
        assert (reg['state']=='cost')==(need>capleft)
        if reg['state']=='ok':
            reply=json.loads(cap['responseBody'])
            ans=reply['message'] if r['modèle']=='deep' else reply['choices'][0]['message']
            calls=[(u['function']['name'],parse(u['function']['arguments'])) for u in (ans.get('tool_calls') or [])]
            if calls:keys.append(digest(json.dumps(calls,sort_keys=True).encode()))
            else:keys.append(None)
        cc=m['cognition'] or {}
        hist.append(dict(id=k,n=i,état=reg['state'],catalogue=cat['status'],octets=cat['sectionBytes'],
                estimé=m['estimatedPromptTokens'],déclaré=reg.get('i',''),fenêtre=m['maxContextTokens'],
                omis=len(m['omittedTurnIds']),compacté=int(m['compactionTriggered']),action=keys[-1] if reg['state']=='ok' else '',
                primaire=cc.get('primary',''),revue=int(cc.get('review',False)),rappel=t['indices'],historique=t['historique'],
                solde=capleft/1e9,nécessaire=need/1e9,coût=reg['amount']/1e9))
    group=[(h,list(it)) for h,it in itertools.groupby(keys) if h]
    series=max([len(els) for _,els in group] or [0])
    edits=[x for x in acts if x['outil']=='workEdit']
    mod.append(dict(id=k,agent=r['agent'],modèle=r['modèle'],catalogues=sum(int(t['catalogue']) for t in tours),
        sans_catalogue=sum(1-int(t['catalogue']) for t in tours),tours=len(tours),lectures_sans_progrès=no_progress,
        rappels=r['indices'],décisions_méta=r['méta'],plans=sum(bool(v.get('cognition')) for v in f),
        séries_actions_max=series,éditions=len(edits),appliquées=r['appliquées'],ancre_invalide=sum(x['code']=='invalid_anchor' for x in edits),
        ambiguës=sum(x['code']=='ambiguous_edit' for x in edits),révision=sum(x['code']=='stale_revision' for x in edits),
        inchangées=sum(x['statut']=='ok' and x['appliqué']=='0' for x in edits)))
    if k=='E72':
        assert keys[2]==keys[4] and len(set(keys[4:]))==1 and series==33
        assert len(b)==38 and no_progress==33 and int(tours[5]['indices'])==1
        assert sum(x['amount'] for x in b[4:])==370725938
        assert [x['historique'] for x in tours[4:]]==[str(x) for x in range(15,148,4)]
        assert all(not x['omittedTurnIds'] and not x['compactionTriggered'] for x in f)
(ROOT/'modules.csv').write_bytes(table(mod))
(ROOT/'contexte.csv').write_bytes(table(hist))
print('Catalogues et modes',Counter(v['catalogue'] for v in hist),Counter(v['primaire'] for v in hist))
print('Projections',Counter(v['compacté'] for v in hist),sum(bool(v['omis']) for v in hist))
print('Comparaisons',len(hist),len(A))
