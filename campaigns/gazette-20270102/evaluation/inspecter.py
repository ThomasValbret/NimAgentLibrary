"""Aide à la revue du contenu des captures hors ligne."""
from pathlib import Path
import sys,re,json
sys.path.insert(0,str(Path.cwd()))
from isolation import STATE
def review(d):
 r=json.loads((d/'recette.json').read_text())
 caps=r['captures']
 print(d.name,'GET',r['http'].get('/'), 'erreurs',','.join(v[0] for v in r['errors']), 'clé',len(r['leak']),'service',len(r['calls']))
 if not caps:return
 if 'inventaire' in str(d):
  btn=caps['bureau']['buttons']
  print('  ', ' '.join((('#'+i) if i else (kind+('.'+str(c).replace(' ','.') if c else '')))+'='+re.sub(r'\s+',' ',title or text or '-')[:18]+('' if shown else '*') for kind,i,c,title,text,shown,_ in btn[:22]))
  return
 for k in ('bureau','page2','retour1','p3','p4','p5','p6','recharge','droite','gauche','apres','mobile','mobile2'):
  if k not in caps:continue
  t=caps[k]
  check=t['text'].lower()
  tell=''.join(str(i+1) if s in check else '.' for i,s in enumerate(['iris','06:12','caisse','grenat','mirabelle','lanternes']))
  vis=' '.join(t['visible']).lower()
  cur=''.join(str(i+1) if s in vis else '.' for i,s in enumerate(['iris','06:12','caisse','grenat','mirabelle','lanternes']))
  print(k,tell,cur,(t['cur'] or t['alt'] or [''])[0],t['dims'][1],len(t['bad']))
 print('  animations',*[str(r.get(k,[]))[:92] for k in ('aller','retour','reduction')])
 for k in ('local','local2','inconnu','service2'):
  if k in caps:
   text=caps[k]['text']
   if k=='local':text=text.split('20 avril ?')[-1]
   if k=='local2':text=text.split('Grenat ?')[-1]
   if k=='inconnu':text=text.split('Mars ?')[-1]
   print(k,re.sub(r'\s+',' ',text)[:175] if k!='service2' else ('Signal 2' in text,r.get('service2HTML')))
 print('  contrat',[(j['route'],j['auth'],j['model'],j['json'],len(j['messages']),'06:54' in str(j['messages']),'marees.csv' in str(j['messages']),'Signal 1' in str(j['messages'])) for j in r['calls']])
if __name__=='__main__':
 stage=STATE/sys.argv[1]
 for d in sorted(stage.glob('H??')):
  if not d.is_dir() or (sys.argv[2:] and d.name not in sys.argv[2:]):continue
  if (d/'recette.json').exists():review(d)
  else:print(d.name,'indisponible')
