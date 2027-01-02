"""Tableau local fourni avec ses données. Aucune télémétrie ni chargement de script externe."""
from pathlib import Path
import csv, json
root=Path(__file__).resolve().parents[1]
def data(f):return list(csv.DictReader((root/f).open(encoding='utf-8-sig')))
runs=data('mesures.csv')
for r in runs:
 p=json.loads((root/'notes'/(r['id']+'.json')).read_bytes())
 r['bilan']=p['report']
 r['échecs_oracle']=[group+' / '+name.removeprefix('test_') for group,g in p['groups'].items() for name,v in g.items() if not v]
 r['modifiés']=p['changed']
 r['demandes']=p['demandes']
template=(root/'evaluation/vue.html').read_text()
modules=data('modules.csv')
for m in modules:
 for k in ['Noms visibles en standard · extrait','Témoin ou référence','Preuve spécifique']:m.pop(k)
doc=dict(runs=runs,tours=data('tours.csv'),familles=data('familles.csv'),modules=modules,
 agents={f.stem:f.read_text() for f in sorted((root/'agents').glob('*.nim'))},mission=(root/'mission.txt').read_text().strip())
out=template.replace('/*DONNEES*/null',json.dumps(doc,ensure_ascii=False,separators=(',',':')).replace('<',r'\u003c'))
(root/'quai.html').write_text(out)
