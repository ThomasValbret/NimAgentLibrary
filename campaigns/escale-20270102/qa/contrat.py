"""Contrôles indépendants injectés après clôture dans la copie en lecture seule."""
import io, unittest as u
from copy import deepcopy
from datetime import datetime
from dataclasses import replace
from schema import Capacite as Cap, Rotation, Demande, Decision, Resultat, Service
from attente import retenir
from embarquement import affecter
from manifeste import exporter, produire
import cli

D=datetime.fromisoformat
T=D('2026-07-14T08:30:00Z')
R=Rotation("S",("X","Y","Z","W"),(Cap(4,2,1),Cap(3,1,1),Cap(2,1,0)),D('2026-07-14T11:00:00+02:00'))
def q(code="A",**kw):
    d=Demande("S",code,1,T,15,"demande","abonne","X","Y",1,0,0,"André")
    return replace(d,**kw)
def file(*ds):return retenir(R,tuple(ds))
def pack(*ds):return affecter(R,tuple(ds))
def raisons(*ds):return tuple(t.motif for t in pack(*ds).decisions)
def csv(*ds):return exporter(Resultat(tuple(Decision(d,m) for d,m in ds),()))
H="rang;dossier;nom;origine;destination;personnes;velos;fauteuils;motif\n"
class Cas(u.TestCase):
    def test_perimetre(self):
        self.assertEqual(file(q(),q(rotation="P",revision=7,action="annulation"),q("X",rotation="T")),(q(),))
    def test_cloture(self):
        d=q(instant=D("2026-07-14T09:00:00Z"))
        self.assertEqual(file(d,q(instant=D('2026-07-14T11:00:01+02:00'),revision=2,action="annulation")), (d,))
    def test_revision(self):
        d=q(revision=3,instant=D("2026-07-14T01:00Z"))
        self.assertEqual(file(q(),d,d,q(revision=2,numero=900)),(d,))
    def test_departage(self):
        d=q(numero=3)
        self.assertEqual(file(q(instant=D("2026-07-14T07:15Z"),numero=5),d,q(numero=1)),(d,))
    def test_annulation(self):
        d=q(action="annulation",revision=2)
        self.assertEqual(file(d,q()),())
        self.assertEqual(file(q(revision=3),d,q()),(q(revision=3),))
    def test_tris(self):
        a,b,c,d,e=q("z",priorite="secours"),q("V",priorite="visiteur"),q("é",numero=0),q("Z"),q("y",instant=D('2026-07-14T08:29Z'))
        self.assertEqual(file(c,a,b,d,e),(a,e,d,c,b))
    def test_nouvelle_heure(self):
        a=q("A",revision=2,instant=D('2026-07-14T08:31Z'))
        self.assertEqual(file(a,q("B"),q()),(q("B"),a))
    def test_segments(self):
        a=q(personnes=3,destination='Z',velos=1,fauteuils=1)
        self.assertEqual(pack(a),Resultat((Decision(a,"OK"),),(Cap(1,1,0),Cap(0,0,0),Cap(2,1,0))))
    def test_partage(self):
        self.assertEqual(raisons(q(personnes=4),q("B",origine="Y",destination="Z",personnes=3),q("C",origine="Z",destination="W",personnes=2)),("OK","OK","OK"))
    def test_priorite_globale(self):
        self.assertEqual(raisons(q(personnes=4),q("B",personnes=2,destination="W",velos=2,fauteuils=1)),("OK","FAUTEUIL"))
    def test_velo(self):
        self.assertEqual(raisons(q(personnes=4,destination="Z",velos=2)),("VELO",))
    def test_atomicite(self):
        a=q(personnes=3,destination="W")
        b=q("B",personnes=4)
        self.assertEqual(pack(a,b),Resultat((Decision(a,"PLACE"),Decision(b,"OK")),(Cap(0,2,1),*R.limites[1:])))
    def test_invariance(self):
        j=(q("Z"),q("B",destination="Z"),q("B",destination="Z"))
        before=deepcopy((R,j))
        self.assertEqual(pack(*j),pack(*reversed(j)))
        self.assertEqual((R,j),before)
        self.assertEqual(pack().reste,R.limites)
    def test_csv(self):
        self.assertEqual(csv((q("α;Z",nom='O"Neil\nA'),"FAUTEUIL")) ,H+'1;"α;Z";"O""Neil\nA";X;Y;1;0;0;FAUTEUIL\n')
    def test_cellules(self):
        for sign in "-+=@":
            d=q(" "+sign+"A",nom="\t "+sign+"non")
            self.assertEqual(csv((d,"OK")),H+"1;' "+sign+"A;'\t "+sign+"non;X;Y;1;0;0;OK\n")
    def test_litteral(self):
        d=q("  abc",nom="'=déjà")
        self.assertEqual(csv((d,"PLACE"),(q("B"),"OK")),H+"1;  abc;'=déjà;X;Y;1;0;0;PLACE\n2;B;André;X;Y;1;0;0;OK\n")
    def test_integration(self):
        a=q(nom='=R',personnes=3,destination='W')
        s=Service(R,(a,q("B")))
        self.assertEqual(produire(s),H+"1;A;'=R;X;W;3;0;0;PLACE\n2;B;André;X;Y;1;0;0;OK\n")
        self.assertEqual(produire(Service(R,())),H)
    def test_commande(self):
        out=io.StringIO()
        self.assertEqual(cli.main(["embarquer","exemples/semaine.json"],out),0)
        from lecture import charger
        self.assertEqual(out.getvalue(),produire(charger("exemples/semaine.json")))
        self.assertGreater(len(out.getvalue().splitlines()),10)
if __name__=='__main__':
    for name in u.defaultTestLoader.getTestCaseNames(Cas):
        result=Cas(name).run()
        print(name,int(result.wasSuccessful()))
        for _,detail in result.failures+result.errors:print(detail)
