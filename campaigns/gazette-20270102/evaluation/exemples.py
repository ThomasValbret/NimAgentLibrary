"""Embarque les fichiers ordinaires des deux exemples, sans caches ni distractions."""
import os,sys,zipfile,hashlib
from pathlib import Path
src=Path(__file__).parent
sys.path.insert(0,str(Path.cwd()))
from isolation import STATE
from corpus import CONN,EDITION,PAGES
def main():
 target=STATE/'bilan'
 for code in ('H21','H32'):
  root=STATE/code/'rendu'
  samples=[CONN,*[EDITION+'/'+n for n in PAGES],'serveur.py','LIRE.md']
  if code=='H21':samples+=['courrier_web/'+f for f in ('index.html','journal.js','style.css')]
  else:samples+=['index.html','app.js','style.css']
  archive=target/f'courrier-{code}.zip'
  with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
   for s in samples:z.write(root/s,s)
  with zipfile.ZipFile(archive) as z:
   assert z.testzip()==None and len(z.namelist())==12
   for s in z.namelist():assert z.read(s)==(root/s).read_bytes()
  print(code,hashlib.sha256(archive.read_bytes()).hexdigest())
if __name__=='__main__':main()
