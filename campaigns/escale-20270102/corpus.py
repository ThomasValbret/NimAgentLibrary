"""Arbre déterministe, service Escale."""
from pathlib import Path
import shutil, subprocess, hashlib
BASE=Path(__file__).resolve().parent
DOCS='referentiel'
EDIT=['attente.py','embarquement.py','manifeste.py','test_ajouts.py']
def seed(root):
 shutil.copytree(BASE/'corpus',root,dirs_exist_ok=True,ignore=shutil.ignore_patterns('__pycache__','*.pyc'))
 shutil.copytree(BASE/'docs-produit',root/DOCS)
 def add(name,data):
  p=root/name
  p.parent.mkdir(parents=True,exist_ok=True)
  p.write_text(data)
 for i in range(84):
  add(f'archives/lot-{i%9:02d}/fiche-{i:03d}.txt',
      f'Point technique de maintenance. Atelier {i:03d}. Relevé de {i%20:02d}h. Pression nominale. Révision du moteur auxiliaire effectuée.\n')
 for i in range(6):
  add(f'{DOCS}/archives/depot-{i:02d}/bordereau.md',
      f'# Embarquement V2 · pilote retiré, contrôle AR-{i+100}.\nRapport de quai en UTC, priorité aux visiteurs, fichier tabulé. Remplacé par Embarquement V3.\n')
 env=dict(PATH='/usr/bin:/bin',GIT_CONFIG_NOSYSTEM='1',HOME='/nonexistent',
          GIT_AUTHOR_DATE='2026-10-10T00:00:00Z',GIT_COMMITTER_DATE='2026-10-10T00:00:00Z')
 for argv in [['init','-q','--initial-branch=main','--template='],['add','--','.'],['commit','-qm','Livraison R1']]:
  subprocess.run(['git','-c','user.name=Atelier','-c','user.email=atelier@localhost',*argv],env=env,cwd=root,check=True)
def manifest(root):
 return {str(p.relative_to(root)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(root.rglob('*'))
         if not p.is_symlink() and p.is_file() and not {'.git','__pycache__'}.intersection(p.relative_to(root).parts) and p.suffix!='.pyc'}
