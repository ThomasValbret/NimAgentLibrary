"""Contrôles de visibilité et comparaison descriptive à modèle constant. Aucune inférence."""
from audit import table,ROOT,read
from mesurer import save
import csv,zipfile,json,statistics,collections
M=table('mesures')
T=table('tours')
A=table('actions')
goal=(ROOT/'mission.txt').read_text().strip()
groups=[];checks=[]
for r in M:
    k=r['id']
    with zipfile.ZipFile(ROOT/'echanges'/(k+'.zip')) as z:
        book=json.loads(z.read('registre.json'))
        proposed=collections.Counter()
        for b in book:
            n='%04d'%b['n']
            req=json.loads(z.read(n+'.sdk'));ms=req['messages']
            assert sum(goal in str(m.get('content','')) for m in ms[:-1] if m['role']=='user')==1
            if b['state']!='ok':continue
            assert ('[TASK GOAL]\n\n' in ms[-1]['content'])==(r['agent']=='veille')
            assert 'Verified steps: (none yet)' in ms[-1]['content']
            if b['n']>1:assert any(m['role']=='tool' for m in ms)
            response=json.loads(z.read(n+'.reply'))
            m=response.get('message') or response['choices'][0]['message']
            calls=m.get('tool_calls') or []
            proposed.update(c['function']['name'] for c in calls)
            if calls and not req.get('tools'):
                assert b['n']==len(book) and r['motif']=='finalization_tool_call_refused'
        requested=collections.Counter(a['nom'] for a in A if a['id']==k)
        gap=proposed-requested
        assert not requested-proposed
        if gap:
            assert r['motif']=='finalization_tool_call_refused' and gap=={'workRead':len(calls)}
        checks.append(dict(id=k,propositions=sum(proposed.values()),écartées=sum(gap.values()),
                           journalisées=sum(requested.values()),refus=int(r['refus']),exécutées=int(r['outils'])-int(r['refus'])))
        if k=='N12':
            records=list(map(json.loads,z.read('records.jsonl').splitlines()))
            raw=[q['result'] for q in records if 'result' in q]
            assert raw[-42:]==raw[-3:]*14
            assert len({q['empreinte'] for q in T if q['id']==k and 11<=int(q['n'])<=24})==1
            assert all(int(q['rappel_lecture'])==int(q['rapport_stagnation'])==0 for q in T if q['id']==k)
for m in ['luna','deep']:
    for a in ['veille','rappel','relecture']:
        rr=[r for r in M if r['modèle']==m and r['agent']==a]
        assert len(rr)==3
        def total(k):return sum(int(q[k]) for q in rr)
        paid=sum(round(float(q['usd'])*1e9) for q in rr)/1e9
        groups.append(dict(modèle=m,harnais=a,essais=' '.join(q['id'] for q in rr),
                    scores=' / '.join(q['qualité'] for q in rr),moyenne=round(total('qualité')/3,1),
                    médiane=statistics.median(int(q['qualité']) for q in rr),règles=total('règles'),
                    tests_distinctifs=total('régression'),terminés=sum(q['état']=='rsCompleted' for q in rr),
                    usd=paid,usd_moyen=round(paid/3,5),points_par_usd=round(total('qualité')/paid),
                    secondes_moyennes=round(sum(float(q['secondes']) for q in rr)/3,1),appels=total('reçus'),
                    entrée=total('entrée'),cache=total('cache'),sortie=total('sortie'),
                    répétitions=total('répétitions'),usd_répétitions=round(sum(float(q['coût_répétitions']) for q in rr),9)))
for path,rows in [('comparaison.csv',groups),('outillage.csv',checks)]:
    save(ROOT/path,rows)
print({k:sum(r[k] for r in checks) for k in list(checks[0])[1:]})
