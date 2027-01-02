"""Deux arbres déterministes, mêmes six fichiers modifiables et trois textes normatifs."""
from pathlib import Path
import shutil, subprocess, hashlib
BASE=Path(__file__).resolve().parent
DOCS='bibliotheque'
EDIT=['money.py','tariffs.py','ledger.py','statement.py','calendar_rules.py','test_regression.py']
def seed(root,bruit):
 shutil.copytree(BASE/'corpus',root,dirs_exist_ok=True,ignore=shutil.ignore_patterns('__pycache__','*.pyc'))
 shutil.copytree(BASE/'docs-produit',root/DOCS)
 def add(name,data):
  p=root/name
  p.parent.mkdir(parents=True,exist_ok=True)
  p.write_text(data)
 if bruit:
  for i in range(240):
   category=['expedition','facturation','tri','transport','retours','collecte'][i%6]
   add(f'archives/secteur-{i%17:02d}/{category}-{i:03d}.txt',
       f'Rapport de site {i:03d}. Logistique interne. Série R2.\n'+
       f'Opération {category}, colis lot {i+90}, {i%13+2} bacs. Montant du stock {i+4},00. Rapprochement manuel. Sans effet sur Relais.\n')
  for i in range(21):
   p=sorted((BASE/'docs-produit').glob('0*.md'))[i%3]
   title=p.read_text().splitlines()[0].replace('R2','R1')
   text=(BASE/'docs-produit/90-historique.md').read_text()
   add(f'{DOCS}/archives/agence-{i//3:02d}/{p.name}',f'{title}\nCirculaire retirée, contrôle AX-{100+i}, remplacée par R2.\n'+text)
  for i in range(12):
   add(f'archives/v0/site-{i:02d}/tariffs.py',f'"""Calcul historique, site {i}. Ne plus utiliser."""\ndef fee(cents):\n    return round(cents * 0.05)\n')
 env=dict(PATH='/usr/bin:/bin',GIT_CONFIG_NOSYSTEM='1',HOME='/nonexistent',
          GIT_AUTHOR_DATE='2026-10-10T00:00:00Z',GIT_COMMITTER_DATE='2026-10-10T00:00:00Z')
 for argv in [['init','-q','--initial-branch=main','--template='],['add','--','.'],['commit','-qm','Livraison R1']]:
  subprocess.run(['git','-c','user.name=Atelier','-c','user.email=atelier@localhost',*argv],env=env,cwd=root,check=True)
def manifest(root):
 return {str(p.relative_to(root)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(root.rglob('*'))
         if not p.is_symlink() and p.is_file() and not {'.git','__pycache__'}.intersection(p.relative_to(root).parts) and p.suffix!='.pyc'}
