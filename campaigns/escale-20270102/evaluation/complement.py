"""Contrôle descriptif supplémentaire sans modification du protocole ni des points."""
from analyse import ROOT,encoded,table,csvdata
from qa.grade import tests,invoke,EDIT
from pathlib import Path
import tempfile,shutil,json,ast,zipfile,sys
def mesure(code):
    with tempfile.TemporaryDirectory() as d:
        case=Path(d)/'cas'
        shutil.copytree(ROOT/'corpus',case)
        if code=='positif':
            module=ast.parse((ROOT/'qa/positif.py').read_text())
            source=ast.literal_eval(next(e.value for e in module.body if isinstance(e,ast.Assign) and e.targets[0].id=='source'))
            for k,v in source.items():(case/k).write_text(v)
        elif code!='initial':
            with zipfile.ZipFile(ROOT/'echanges'/(code+'.zip')) as z:
                for k in EDIT:
                    if 'rendu/'+k in z.namelist():(case/k).write_bytes(z.read('rendu/'+k))
                    else:(case/k).unlink()
        shutil.copyfile(ROOT/'evaluation/sonde.py',case/'sonde.py')
        ok,n,log=tests(case,'test_import','test_public','test_ajouts')
        rc,out=invoke(case,'sonde.py')
        data=None
        if rc==0:
            try:data=json.loads(out)
            except ValueError:pass
        valid=isinstance(data,list) and len(data)==258 and all(isinstance(s,str) for s in data)
        return dict(suite=ok,tests=n,empreintes=data if valid else [],erreur='' if valid else out)

if __name__=='__main__':
    items={c:mesure(c) for c in ['positif','initial']+([r['id'] for r in csvdata('mesures.csv')] if len(sys.argv)==1 else [])}
    ref=items['positif']['empreintes']
    assert len(ref)==258 and items['positif']['suite'] and all(len(h)==64 for h in ref)
    rows=[]
    for k,v in items.items():
        dif=[i for i,(a,b) in enumerate(zip(ref,v['empreintes'])) if a!=b] if v['empreintes'] else list(range(258))
        rows.append(dict(id=k,suite=int(v['suite']),tests=v['tests'],traversée=int(0 not in dif),semaine=int(1 not in dif),
                         synthétiques=256-sum(i>1 for i in dif),premier_écart=next((str(i-2) for i in dif if i>1),'')))
    if len(sys.argv)==1:
        (ROOT/'preuves/complement.json').write_bytes(encoded(items))
        (ROOT/'complement.csv').write_bytes(table(rows))
    print(table(rows).decode('utf-8-sig'))
