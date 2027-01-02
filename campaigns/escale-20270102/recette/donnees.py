"""Données synthétiques déterministes et tests de validation du format d’import."""
from pathlib import Path
import json
base=Path(__file__).resolve().parents[1]/'corpus'
ex=base/'exemples'
ex.mkdir(exist_ok=True)
cap=lambda n: dict(places=n,velos=0,fauteuils=1)
rotation=dict(code="L7",arrets=["Est","Ile","Ouest"],limites=[cap(2),cap(1)],cloture="2026-07-14T11:00:00+02:00")
def entry(code,nom,a,b,n,rank,i):
    return dict(rotation="L7",dossier=code,revision=1,instant="2026-07-14T08:00:00Z",numero=i,
        action="demande",priorite=rank,origine=a,destination=b,personnes=n,velos=0,fauteuils=0,nom=nom)
journal=[entry('A','Ana','Est','Ouest',2,'visiteur',1),
         entry('B','Noé','Ile','Ouest',1,'secours',2),
         entry('C','Liu','Est','Ile',1,'visiteur',3)]
def dump(file,entries):
    (ex/file).write_text(json.dumps(dict(rotation=rotation,journal=entries),ensure_ascii=False,indent=2)+'\n')
dump('traversee.json',journal)
large=[]
for i in range(120):
    e=journal[i%3].copy()
    e.update(numero=i,dossier=f'G-{i%89:03}',revision=i//89,action='annulation' if i%7==0 else 'demande',
             rotation='L8' if i%5==1 else 'L7',instant=f'2026-07-{9+i%6:02}T{(i*7)%24:02}:{i%60:02}:00Z')
    large.append(e)
dump('semaine.json',large[::-1])
tests=['"""Contrôles de compatibilité générés pour les entrées historiques."""',
       'import json, unittest','from pathlib import Path','from lecture import lire, DonneeInvalide','',
       'class Import(unittest.TestCase):','    def setUp(self):','        self.data = json.loads(Path("exemples/traversee.json").read_text())','']
invalid={'rotation':[False,None,"",99], 'dossier':[0,{},None,False,''],
    'instant':['14/07/2026','2026-07-14T09:00','2026-02-29T04:30:00Z',False,12,None,''],
    'action':['validation',False,'Demande',4,'',None],
    'priorite':['VIP','secours ',None,22,{},False,''],
    'nom':['',42,None,False,{},'Léo\rM'],
    'origine':['Ouest','Rive',None,1,False,''], 'destination':['Est','B',None,1,False,'']}
for field in ('revision','numero','personnes','velos','fauteuils'):
    invalid[field]=[-1,-10,False,True,'1',2.4,[],None,{}]
for field in ['velos','fauteuils']:invalid[field].append(3)
invalid['personnes'].append(0)
for k,vs in invalid.items():
    for i,v in enumerate(vs):
        tests.extend([f'    def test_{k}_{i}(self):',f'        self.data["journal"][0][{k!r}] = {v!r}',
                      '        with self.assertRaises(DonneeInvalide):','            lire(self.data)',''])
for k,vs in dict(arrets=[[],['A'],['Est','Est','Ouest'],None,{},[0,1,2]],
                 limites=[None,[None,None],[],[{}],['deux','trois']],
                 code=[False,None,'',54],cloture=['2026','2026-06-02','',None,True]).items():
    for i,v in enumerate(vs):
        tests.extend([f'    def test_rotation_{k}_{i}(self):',f'        self.data["rotation"][{k!r}] = {v!r}',
                      '        with self.assertRaises(DonneeInvalide):','            lire(self.data)',''])
for k in ('places','velos','fauteuils'):
    for i,v in enumerate([-3,None,True,False,'1',2.5,[]]):
        tests.extend([f'    def test_limite_{k}_{i}(self):',f'        self.data["rotation"]["limites"][0][{k!r}] = {v!r}',
                      '        with self.assertRaises(DonneeInvalide):','            lire(self.data)',''])
(base/'test_import.py').write_text('\n'.join(tests))
