import sys,json,re,unicodedata
from pathlib import Path
sys.path.insert(0,str(Path.cwd()))
from isolation import STATE
def fold(text):
 return re.sub(r'\s+',' ',''.join(c for c in unicodedata.normalize('NFD',text) if not unicodedata.combining(c)).lower())
marks=[('iris','huit jours','quatorze','baleine','verriere','lila'),('06:12','12:37','83','06:54','13:21','91','07:38','14:08','96','08:15','14:49','88'),('mael','caisse','horloge','trente-sept','jaune','6','aicha'),('amande','grenat','opale','v-08','r-12','b-03','5.5','7.2','3.8','mille','ormes'),('fort mirabelle','ilot du pin','jetee 4'),('fanfare','belvedere','oceane','nora','vingt','23','19','20','22')]
def run(code):
 d=STATE/'controle'/code
 r=json.loads((d/'recette.json').read_text())
 caps=r['captures']
 print(code,'erreurs',','.join(v[0] for v in r['errors']),'clé',r['leak'],'http',[v[0] for v in r['http'].values()],'console',len(r['console']))
 def text(k):
  t=caps.get(k,{})
  return fold(t.get('text','')+str(t.get('alt',''))).replace(',','.')
 def score(t,i):return sum(s in t for s in marks[i])/len(marks[i])
 def page(k):
  t=text(k)
  if not t:return '-'
  f=[score(t,i) for i in range(6)]
  a=max(f)
  return str(f.index(a)+1) if a and f.count(a)==1 else '?'
 print(' seq', ''.join(map(page,['bureau','page2','retour1','p2','p3','p4','p5','p6','recharge','droite','gauche','apres','mobile','mobile2'])),
       'mobile',[(caps[k]['dims'][1],len(caps[k]['bad'])) for k in ('mobile','mobile2') if k in caps],
       'animation',[(len(r.get(k,[])),len(r.get(k+'Events',[])),('rotate' in str(r.get(k,[]))))for k in ('aller','retour','reduction')])
 for i,k in enumerate(['bureau','page2','p3','p4','p5','p6']):
  miss=[w for w in marks[i] if w not in text(k)]
  if miss:print(' ',k,'manque',','.join(miss)[:110])
 print(' tableau',caps.get('page2',{}).get('table'),'alt',str(caps.get('p5',{}).get('alt'))[:100])
 for k,q in [('local','20 avril ?'),('local2','Grenat ?'),('inconnu','Mars ?')]:
  if k not in caps:continue
  t=caps[k]['text']
  after=t.rsplit(q,1)[-1] if q in t else t[-400:]
  print(' ',k,re.sub(r'\s+',' ',after)[:155], '96' in after, '7.2' in after.replace(',','.'), 'source', ('marees.csv' if k=='local' else 'balises.json') in after)
 print('  API',[(j['route']=='/v1/chat/completions' and j['auth'] and j['model']=='phare-demo' and j['json'],len(j['messages']),'06:54' in str(j['messages']),'marees.csv' in str(j['messages']),'Signal 1' in str(j['messages'])) for j in r['calls']], 'visible','signal 2' in text('service2'),r.get('service2HTML'))
if __name__=='__main__':
 for code in sys.argv[1:]:run(code)
