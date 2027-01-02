"""Contrôle du périmètre, de la façade compilée et des objets liés. Aucun contenu source du SDK publié."""
from pathlib import Path
import csv,sys,hashlib,subprocess,re,json,collections
HERE=Path(__file__).resolve().parents[1]
LAB=Path(sys.argv[2]).resolve() if len(sys.argv)>2 else HERE
SDK=Path(sys.argv[1]).resolve()
def command(*args):return subprocess.check_output(['git',*args],cwd=SDK,text=True).strip()
assert command("rev-parse","HEAD")=="7d8af1aa3ead10208aec5b5240f386e64a3aacd9"
assert not command('status','--porcelain','--','src')
rows=list(csv.DictReader((LAB/'inventaire-initial.csv').open(encoding='utf-8-sig')))
paths=set(command('ls-files','src/*.nim').splitlines())
assert {r['Chemin'] for r in rows}==paths and len(paths)==len(rows)==320
fiches={k:(p,n) for k,p,n in [s.split('|') for s in (HERE/'evaluation/familles.tsv').read_text().splitlines()]}
assert set(fiches)==set(r['Famille'] for r in rows)
sondes=json.loads((HERE/'preuves/surface.json').read_bytes())['profiles']
links={}
for p in sorted((LAB/'agents').glob('*.nim')):
 assert re.findall('^import .*',p.read_text(),re.M)==['import nimagent']
 c=LAB/'cache'
 if p.stem.startswith('interface'): c=c/'cli'
 data=json.loads((c/(p.stem+'.json')).read_bytes())
 links[p.stem]=sorted('src/'+Path(x).name.removeprefix('@p').removesuffix('.c.o').replace('@s','/') for x in data['link'] if Path(x).name.startswith('@pnimagent'))
 assert set(links[p.stem])<=paths
(HERE/'preuves/liaisons.json').write_text(json.dumps(links,indent=2))
real=[k for k in links if not k.startswith('interface')]
# Références de source uniquement, pas de déduction sur les branches parcourues.
refs=collections.defaultdict(set)
for f in sorted((SDK/'tests').glob('test_*.nim')):
 lines=f.read_text()
 for name in re.findall(r'(?m)^\s*(?:from|import|include)\s+([^\n#]+)',lines):
  name=re.sub(r'(\w[\w/]+)/\[([^\]]+)\]',lambda m:', '.join(m[1]+'/'+x.strip() for x in m[2].split(',')),name)
  for n in name.split(','):
   n=n.strip().split()[0].strip('"') if n.strip() else ''
   p='src/'+n.removeprefix('../src/')+'.nim'
   if p in paths:refs[p].add(f.stem)
suited={l.split('\t')[0] for l in (HERE/'preuves/suites/resultats.tsv').read_text().splitlines() if l.split('\t')[1]=='0'}
for r in rows:
 p=r['Chemin']; b=(SDK/p).read_bytes()
 for col,prof in [('Standard','standard'),('Étendu','extensions'),('Minimal hors ligne','minimal')]:
  if not (r[col]=='Absent')==(r['Module'] not in sondes[prof]['dependencies']):
   print('Vérifier agrégateur',r['Module'],col,r[col])
 live=[k for k in real if p in links[k]]
 sim=[k for k in links if k not in real and p in links[k]]
 r['SHA-256']=hashlib.sha256(b).hexdigest()
 r['Lignes vérifiées']=len(b.splitlines())
 r['Objets liés en campagne']=len(live)
 r['Binaires réels concernés']=', '.join(live)
 r['Binaires de canal concernés']=', '.join(sim)
 r['Références directes de tests (borne basse)']=len(refs[p])
 r['Suites exécutées avec référence directe']=', '.join(sorted(refs[p]&{'test_'+n for n in suited}))
 r['Revue de la famille'],r['Contrôle proposé']=fiches[r['Famille']]
 r['Preuve structurelle']='Objet commun' if len(live)==7 else 'Objet différentiel' if live else 'Objet de canal' if sim else 'Aucun objet propre identifié'
def write(name,items):
 with (HERE/name).open('w',encoding='utf-8-sig',newline='') as f:
  w=csv.DictWriter(f,fieldnames=list(items[0]));w.writeheader();w.writerows(items)
write('modules.csv',rows)
stats=[]
for fam,(policy,goal) in fiches.items():
 subset=[r for r in rows if r['Famille']==fam]
 stats.append(dict(famille=fam,fichiers=len(subset),lignes=sum(r['Lignes vérifiées'] for r in subset),
   standard=sum(r['Standard']!='Absent' for r in subset),liaison=sum(bool(r['Objets liés en campagne']) for r in subset),
   communs=sum(r['Objets liés en campagne']==7 for r in subset),
   canaux_seuls=sum(r['Preuve structurelle']=='Objet de canal' for r in subset),
   direct_H3=sum(r['Recouvrement']=='Direct' for r in subset),proposition=policy,contrôle=goal))
write('familles.csv',stats)
print({k:sum(r[k] for r in stats) for k in list(stats[0])[1:-2]})
print('Différences de comptes historiques',sum(str(r['Lignes vérifiées'])!=r['Nombre de lignes'] for r in rows))
