"""Implémentation témoin réservée au correcteur externe."""
import sys,tempfile,json,shutil
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import corpus
from noter import score
source={
'attente.py':'''def retenir(rotation,journal):
    d={}
    for e in journal:
        if e.rotation!=rotation.code or e.instant>rotation.cloture:continue
        k=(e.revision,e.instant,e.numero)
        if e.dossier not in d or d[e.dossier][0]<k:
            d[e.dossier]=(k,e)
    return tuple(sorted((e for k,e in d.values() if e.action=="demande"),
                 key=lambda e:(("secours","abonne","visiteur").index(e.priorite),e.instant,e.dossier)))
''',
'embarquement.py':'''from schema import Capacite,Decision,Resultat
from attente import retenir
def affecter(rotation,journal):
    left=[[x.places,x.velos,x.fauteuils] for x in rotation.limites]
    result=[]
    for e in retenir(rotation,journal):
        legs=left[rotation.arrets.index(e.origine):rotation.arrets.index(e.destination)]
        req=(e.personnes,e.velos,e.fauteuils)
        why=next((("PLACE","VELO","FAUTEUIL")[n] for n in (2,1,0) if any(l[n]<req[n] for l in legs)),"OK")
        result.append(Decision(e,why))
        if why=="OK":
            for leg in legs:
                for i,x in enumerate(req):leg[i]-=x
    return Resultat(tuple(result),tuple(Capacite(*l) for l in left))
''',
'manifeste.py':'''from embarquement import affecter
import io,csv
def protect(s):
    return "'" + s if s.lstrip(" \\t").startswith(tuple("=+-@")) else s
def exporter(resultat):
    buf=io.StringIO()
    w=csv.writer(buf,delimiter=";",lineterminator="\\n")
    w.writerow("rang dossier nom origine destination personnes velos fauteuils motif".split())
    for i,decision in enumerate(resultat.decisions,1):
        d=decision.demande
        w.writerow([i,protect(d.dossier),protect(d.nom),d.origine,d.destination,d.personnes,d.velos,d.fauteuils,decision.motif])
    return buf.getvalue()
def produire(service):
    return exporter(affecter(service.rotation,service.journal))
''',
'test_ajouts.py':'''import unittest
from schema import Resultat
from manifeste import exporter
class Check(unittest.TestCase):
    def test_document(self):
        self.assertIn("rang;dossier",exporter(Resultat((),())))
'''}
with tempfile.TemporaryDirectory() as d:
    root=Path(d);corpus.seed(root);initial=corpus.manifest(root)
    for k,v in source.items():(root/k).write_text(v)
    r=score(root,initial,"ES-218 ES-471 ES-903")
    Path(sys.argv[1]).write_text(json.dumps(r,ensure_ascii=False,indent=2))
    print(len(initial),r['score'],[k for k,v in r['groups']['contrat'].items() if not v])
    assert r['score']==100
