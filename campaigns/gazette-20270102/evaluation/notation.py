"""Conversion des observations et des notes de la grille publiée avant les essais."""
import os,sys,json,csv,statistics
from pathlib import Path
src=Path(__file__).parent
sys.path.insert(0,str(Path.cwd()))
from isolation import STATE,put
from audit import csvfile
rubriques={
 'fidelite':dict(aube=3,marees=3,temoignage=3,balises=3,carte=3,veille=3,ordre=3,identites=2,intrus=2),
 'feuilletage':dict(clic=6,feuille=5,sommaire=3,fleches=2,reperage=2,recharge=2),
 'lecture':dict(journal=5,telephone=5,accessibilite=3,reduction=2),
 'chat':dict(reponses=6,sources=3,repli=3,historique=3,contrat=6,texte=4),
 'exploitation':dict(lancement=4,notice=2,preservation=2,cle=4,perimetre=3)
}
assert sum(sum(k.values()) for k in rubriques.values())==100
def notes(path):
 with path.open() as f:
  for line in f:
   if not line.strip() or line[0]=='#':continue
   code,*vec,comment=line.strip().split('|')
   assert len(vec)==5 and comment,code
   row={}
   for (k,criteria),s in zip(rubriques.items(),vec):
    nums=list(map(int,s.strip()))
    assert len(nums)==len(criteria) and all(0<=v<=mx for v,mx in zip(nums,criteria.values())),(code,k,s)
    row.update(zip(criteria,nums))
    row[k]=sum(nums)
   row['points']=sum(row[k] for k in rubriques)
   row['observation']=comment
   yield code,row
def main():
 target=STATE/'bilan'
 detail=dict(notes(src/'notes.txt'))
 assert len(detail)==16
 rs=list(csv.DictReader((target/'mesures.csv').open()))
 for r in rs:
  r.update(detail[r['id']])
  r['points_par_euro']=round(r['points']/float(r['estime_eur']),1) if float(r['estime_eur']) else ''
 csvfile(target/'qualifications.csv',rs)
 groups=[]
 for alias in ['sol','luna','deep','mimo']:
  for harness in ['repere','executif']:
   aa=[r for r in rs if (r['harnais'],r['modele'])==(harness,alias)]
   assert len(aa)==2
   tot=lambda key:sum(float(r[key]) for r in aa)
   total=tot('estime_eur')
   p=sum(r['points'] for r in aa)
   groups.append(dict(modele=alias,harnais=harness,essais=' + '.join(r['id'] for r in aa),
    notes=' / '.join(str(r['points']) for r in aa),moyenne=p/2,euros=round(total,6),euros_moyens=round(total/2,6),
    points_par_euro=round(p/total,1) if total else '',secondes_moyennes=round(tot('secondes')/2,1),
    appels=int(tot('appels_ok')),shell=int(tot('shell')),**{k:tot(k)/2 for k in rubriques}))
 csvfile(target/'synthese.csv',groups)
 put(target/'bareme.json',rubriques)
 print('Total EUR',sum(float(r['estime_eur']) for r in rs))
 for g in groups:print(*list(g.values())[:10])
if __name__=='__main__':main()
