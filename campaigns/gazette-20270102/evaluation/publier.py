"""Vue autonome des scores, des captures et du coût par harnais."""
import json,base64,csv,subprocess,re,html
from pathlib import Path
src=Path(__file__).parent
import sys
sys.path.insert(0,str(Path.cwd()))
from isolation import STATE
from sources_rapport import html_section
target=STATE/'bilan'
def getcsv(name):
 return list(csv.DictReader((target/name).open()))
rs=getcsv('qualifications.csv')
gs=getcsv('synthese.csv')
grid=json.loads((target/'bareme.json').read_text())
verdict=json.loads((src/'verdict.json').read_text())
photos={}
for r in rs:
 r['observation']=html.escape(r['observation'])
 d=STATE/'controle'/r['id']
 photos[r['id']]={}
 for p in d.glob('*.png'):
  if p.stem not in ['bureau','mobile','aller','page2','p3','p4','p5','p6','local','service2']:continue
  content=subprocess.check_output(['magick',str(p),'-strip','-quality','83','webp:-'])
  photos[r['id']][p.stem]='data:image/webp;base64,'+base64.b64encode(content).decode()
data=json.dumps(dict(rows=rs,groups=gs,grid=grid,verdict=verdict,photos=photos),ensure_ascii=False,separators=(',',':')).replace('<','\\u003c')
(target/'gazette.html').write_text((src/'vue.html').read_text().replace('__SOURCES__',html_section()).replace('__DATA__',data))
