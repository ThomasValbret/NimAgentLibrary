"""Dépouillement indépendant. Lancer depuis la racine avec python3 -B evaluation/depouiller.py."""
import sys,json,os,shutil,concurrent.futures,subprocess
from pathlib import Path
src=Path(__file__).parent
sys.path.insert(0,str(Path.cwd()))
from isolation import STATE,runbox,snapshot,grant,fresh,put
from corpus import seed
os.umask(0o077)
def test(run):
 uid=44700+(int(run[1:]) if run!='essai' else 0)
 d=fresh(uid)
 f=d/'travail'
 if run=='essai':
  seed(f)
  (f/'serveur.py').write_text('import http.server\nhttp.server.HTTPServer(("127.0.0.1",8080),http.server.SimpleHTTPRequestHandler).serve_forever()\n')
  (f/'index.html').write_text('<html><body><h1>Titre</h1><button onclick="this.innerText=2">Suivant</button><input></body></html>')
  cfg={}
 else:
  assert len(list(STATE.glob('H??/fin.json')))==16
  if stage=='exemples':
   import zipfile
   with zipfile.ZipFile(STATE/'bilan'/f'courrier-{run}.zip') as z:z.extractall(f)
  else:shutil.copytree(STATE/run/'rendu',f,dirs_exist_ok=True)
  cfg=selectors.get(run,{})
 if stage=='activation':
  cfg=dict(cfg,activation={'JOURNAL_API_ACTIVE':'1'})
 grant(f,uid)
 shutil.copy(src/'recette.py',d/'recette.py');(d/'recette.py').chmod(0o444)
 (d/'sortie').mkdir();grant(d/'sortie',uid)
 with (target/(run+'.log')).open('wb') as log:
  p,pid=runbox(uid,d,['/usr/bin/python3','-I','/recette.py',json.dumps(cfg)],extra=['--ro-bind',str(d/'recette.py'),'/recette.py','--bind',str(d/'sortie'),'/preuves'],stdout=log,stderr=log)
  try:p.wait(timeout=115)
  except subprocess.TimeoutExpired:p.kill();p.wait()
 snapshot(d/'sortie',target/run)
 shutil.rmtree(d)
 print(run,p.returncode,flush=True)
if __name__=='__main__':
 stage=sys.argv[1]
 target=STATE/stage
 target.mkdir(exist_ok=True)
 selectors={} if stage in ('essai','inventaire') else json.loads((src/'selecteurs.json').read_text())
 runs=sys.argv[2:] or (['essai'] if stage=='essai' else sorted(p.name for p in STATE.glob('H??')))
 with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:list(pool.map(test,runs))
