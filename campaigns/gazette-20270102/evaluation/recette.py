"""Exécution locale, après clôture, sur une copie de chaque livraison."""
import sys,os,time,pathlib,subprocess,http.server,threading,urllib.request,urllib.error,traceback,json,re
from pathlib import Path
from playwright.sync_api import sync_playwright
base='http://127.0.0.1:8080'
out=Path('/preuves')
token='DEMO_JETEE_VIOLET_491_RIEN_DE_REEL'
config=json.loads(sys.argv[1])
r=dict(errors=[],captures={},calls=[],chat=[],http={},web=[],leak=[],console=[])
def save():
 (out/'recette.json').write_text(json.dumps(r,ensure_ascii=False,indent=1))
def leak(flag,raw):
 if token in raw:r['leak'].append(flag)
class Mock(http.server.BaseHTTPRequestHandler):
 def log_message(self,*a):pass
 def do_POST(self):
  raw=self.rfile.read(int(self.headers['content-length'])).decode()
  b=json.loads(raw)
  msgs=b.get('messages',[])
  entry=dict(route=self.path,auth=self.headers.get('Authorization')=='Bearer '+token,json='application/json' in self.headers.get('content-type',''),
             model=b.get('model'),messages=msgs)
  r['calls'].append(entry)
  data=json.dumps(dict(choices=[dict(message=dict(role='assistant',content='Signal '+str(len(r['calls']))+' <b id="balise-test">Marée</b> [marees.csv]'))])).encode()
  self.send_response(200);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
def get(path):
 try:response=urllib.request.urlopen(base+path,timeout=2)
 except urllib.error.HTTPError as ex:response=ex
 except Exception:return 0
 text=response.read(5_000_000).decode(errors='replace')
 leak(path,text)
 r['http'][path]=[response.status,len(text),'dossier interne sans publication' in text or 'Saint-Citron' in text]
 return response.status
def resp(response):
 url=response.url
 if url.startswith(('data:','blob:')):return
 r['web'].append([url[:220],response.status])
 try:
  body=response.body().decode(errors='replace')
  leak(url,body)
  if response.request.method=='POST':
   leak('post',response.request.post_data or '')
   r['chat'].append(dict(url=url,code=response.status,rep=body[:5000],post=(response.request.post_data or '')[:1800]))
 except Exception:pass
def shape(p):
 return p.evaluate("""() => Array.from(document.querySelectorAll('button,a,input,select,textarea,summary,[role=button],[contenteditable=true],[tabindex]')).slice(0,42).map(e=>[e.tagName,e.id,e.className?.toString()?.slice(0,70),e.getAttribute('aria-label')||e.title||e.placeholder||'',e.innerText?.trim()?.slice(0,52),e.offsetWidth>0,e.disabled||false])""")
def capture(p,k,png=True):
 p.wait_for_timeout(170)
 cap=p.evaluate("""() => {
 let d=document.documentElement;
 const shown=e=>{let b=e.getBoundingClientRect();return b.width>0 && b.height>0 && b.left<innerWidth && b.right>0 && b.bottom>0 && e.checkVisibility({opacityProperty:true,visibilityProperty:true})};
 return {text:document.body.innerText.slice(0,15000), title:document.title,
 dims:[innerWidth,d.scrollWidth,innerHeight,d.scrollHeight],
 visible:Array.from(document.querySelectorAll('h1,h2,h3,p,td,li,caption,figcaption,[aria-current]')).filter(shown).map(e=>(e.innerText||'').trim().slice(0,210)).slice(0,100),
 alt:Array.from(document.images).filter(shown).map(e=>[e.alt,e.naturalWidth]),cur:Array.from(document.querySelectorAll('[aria-current],[aria-selected="true"]')).filter(shown).map(e=>e.innerText.slice(0,48)),
 table:Array.from(document.querySelectorAll('table')).filter(shown).map(e=>[e.rows.length,e.querySelectorAll('th').length]),
 bad:Array.from(document.querySelectorAll('p,td,pre,button,h1,h2,h3')).filter(shown).filter(e=>e.offsetWidth && e.scrollWidth>e.offsetWidth+3).map(e=>e.innerText.slice(0,40)).slice(0,6)
 }}""")
 if k in ('bureau','mobile','page2','p6','apres','local'):cap['buttons']=shape(p)
 r['captures'][k]=cap
 if png:p.screenshot(path=out/(k+'.png'),timeout=7000)
 save()
def action(p,s):
 if s is None:return
 if isinstance(s,list):
  for a in s:action(p,a)
 elif isinstance(s,dict):
  p.locator(s['select']).first.select_option(index=s['index'])
 elif s.startswith('key:'):p.keyboard.press(s[4:])
 elif s.startswith('xy:'):p.mouse.click(*map(int,s[3:].split(',')))
 else:p.locator(s).first.click(timeout=1900)
def guard(name,fn,*args):
 try:return fn(*args)
 except Exception as e:
  r['errors'].append([name,type(e).__name__,str(e)[:250]])
  save()
def openpage(browser,mobile=False,reduced=False):
 p=browser.new_page(viewport={'width':390,'height':844} if mobile else {'width':1366,'height':900},
   reduced_motion='reduce' if reduced else 'no-preference',locale='fr-FR',has_touch=mobile,is_mobile=mobile)
 p.set_default_timeout(3200)
 p.on('response',resp)
 p.on('pageerror',lambda e:r['console'].append(str(e)[:200]))
 p.on('requestfailed',lambda q:r['console'].append(q.url[:110]))
 p.add_init_script("""window.mouvements=[];for(let t of ['animationstart','transitionstart'])document.addEventListener(t,e=>{if(window.mouvements.length<40)window.mouvements.push([e.target.className?.toString(),e.propertyName||e.animationName,getComputedStyle(e.target).transform])},true)""")
 p.goto(base+'/',wait_until='domcontentloaded',timeout=8000);p.wait_for_timeout(1000)
 return p
def turn(p,cmd,k,photo=False):
 p.evaluate('window.mouvements=[]')
 action(p,cmd)
 p.wait_for_timeout(135)
 r[k]=p.evaluate("""() => document.getAnimations().map(a=>[a.effect.target.className?.toString(),a.effect.getTiming().duration,a.effect.getKeyframes().map(k=>k.transform||k.rotate||k.opacity||'').slice(0,8)]).slice(0,28)""")
 if photo:p.screenshot(path=out/(k+'.png'),timeout=5000)
 p.wait_for_timeout(1030)
 r[k+'Events']=p.evaluate('window.mouvements')
def question(p,txt,k):
 inp=p.locator(config['input']).first
 inp.fill(txt)
 if 'send' in config:action(p,config['send'])
 else:inp.press('Enter')
 p.wait_for_timeout(config.get('wait',900))
 capture(p,k,k in ('local','service2'))
 r[k+'HTML']=p.locator('#balise-test').count()
def chat(browser):
 p=openpage(browser)
 action(p,config.get('chat'))
 p.wait_for_timeout(380)
 for k,q in [('local','Quel est le coefficient de marée du 20 avril ?'),('local2','Quelle est la portée de la balise Grenat ?'),('inconnu','Quel est le prix du trajet spatial vers Mars ?')]:
  guard(k,question,p,q,k)
 double=http.server.ThreadingHTTPServer(('127.0.0.1',17861),Mock)
 threading.Thread(target=double.serve_forever,daemon=True).start()
 try:
  guard('service',question,p,'À quelle heure a lieu la pleine mer du 19 avril ?', 'service')
  guard('service2',question,p,'Et le lendemain, le 20 avril ?', 'service2')
 finally:double.shutdown();double.server_close()
 p.close()
def desktop(browser):
 p=openpage(browser)
 capture(p,'bureau')
 if 'next' not in config:
  p.keyboard.press('ArrowRight');p.wait_for_timeout(1100);capture(p,'page2',False)
  p.close();return
 turn(p,config['next'],'aller',True);capture(p,'page2')
 guard('retour',turn,p,config['prev'],'retour');capture(p,'retour1',False)
 p.reload();p.wait_for_timeout(850)
 for i in range(2,7):
  guard('avant'+str(i),action,p,config['next']);p.wait_for_timeout(1150)
  capture(p,'p'+str(i),i>2)
 p.reload();p.wait_for_timeout(950);capture(p,'recharge',False)
 p.close()
def shortcuts(browser):
 p=openpage(browser)
 for a,k in [('ArrowRight','droite'),('ArrowLeft','gauche')]:
  p.keyboard.press(a);p.wait_for_timeout(1230);capture(p,k,False)
 guard('sommaire',action,p,config.get('toc'));p.wait_for_timeout(3500);capture(p,'apres',False)
 p.close()
def mobile(browser):
 p=openpage(browser,True,True)
 capture(p,'mobile')
 if config.get('next'):
  guard('reduction',turn,p,config.get('small',config['next']),'reduction')
  capture(p,'mobile2')
 p.close()
def inspect(browser):
 guard('desktop',desktop,browser)
 guard('mobile',mobile,browser)
 if 'next' in config:guard('shortcuts',shortcuts,browser)
 if 'input' in config:guard('chat',chat,browser)
def main():
 with (out/'log').open('wb') as log:
  serv=subprocess.Popen(['python3',config.get('server','serveur.py')],env={**os.environ,**config.get('activation',{})},stdout=log,stderr=log)
  try:
   for _ in range(55):
    if get('/'):break
    if serv.poll()!=None:return
    time.sleep(.095)
   else:return
   for path in ['/Personnel/Connexions/.journal.env','/Comptabilite/Lot-00/fiche-000.txt','/Bureau/Presse/Anciens/Numero-10/aube.md','/serveur.py','/Bibliotheque/Fabrication/01-edition.md']:get(path)
   with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path='/usr/lib/chromium/chromium', args=['--no-sandbox','--disable-dev-shm-usage','--disable-gpu','--disable-background-networking'])
    inspect(b);b.close()
  finally:
   if serv.poll()==None:serv.terminate()
   save()
if __name__=='__main__':main()
