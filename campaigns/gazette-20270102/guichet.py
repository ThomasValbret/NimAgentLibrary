"""Pont de transport. Les outils ne sont ni synthétisés, ni sélectionnés, ni exécutés ici."""
import http.client,http.server,hashlib,hmac,datetime,json,os,time
from isolation import put
import bridge
# Prix en nanodollars par jeton, crédits en nanodollars par mission.
RATE={
 'sol': ('gpt-6.2-sol',2000,100,2500,10000,2150000000),
 'luna': ('gpt-6-luna',100,10,125,500,400000000),
 'deep': ('deepseek-v4-pro:0813',1320,44,0,3960,1075000000),
 'mimo': ('mimo-v2.6-pro',435,3.6,0,870,750000000)}
RATE={a:(*v[:-1],v[-1]*88//100) for a,v in RATE.items()}
TOOLS={'workShell','artifactRead','read_context_fragment','searchDiscovery','scopeDiscover',
       'scopeReadFile','searchRelevantPassages','cognitiveCompute','searchDocuments'}
def sha(b):return hashlib.sha256(b).hexdigest()
def price(alias,i,o,c,w,off):
 _,a,b,d,e,_=RATE[alias]
 assert min(i,o,c,w)>=0 and i>=c+w
 if alias in ('sol','luna'):
  return (a*(i-c-w)+c*b+w*d)*(2 if i>272000 and alias=='sol' else 1)+o*e*(3 if i>272000 and alias=='sol' else 2)//2
 if alias=='mimo':return (i-c)*a+(c*36+9)//10+o*e
 return ((i-c)*a+c*b+o*e)//(2 if off else 1)
def offpeak(ts):
 t=datetime.datetime.fromtimestamp(ts,datetime.timezone.utc)
 return t.weekday()>=5 or t.hour<11 or t.hour>=19
def reserve(alias,body,available):
 # Un octet par jeton, marge pour le gabarit et les noms de messages.
 m,a,b,d,e,cap=RATE[alias]
 native=alias in ('mimo','deep')
 if native:
  volume=len(json.dumps(body,ensure_ascii=False).encode())
 else:
  body.setdefault('max_completion_tokens',128000)
  volume=len(bridge.encode(body))
 upper=volume+8192+64*(len(body['messages'])+len(body.get('tools',[])))
 # Borne de contexte déclarée à Ollama. Plafond physique d'entrée de Sol.
 if native:upper=min(upper,131072)
 long=alias=='sol' and upper>272000
 needed=upper*max(a,d)*(2 if long else 1)
 per=e*(3 if long else 2)//2
 field='num_predict' if native else 'max_completion_tokens'
 dst=body['options'] if native else body
 maximum=131072 if native else 128000
 limit=min(maximum,dst.get(field,maximum),(available-needed)//per)
 if limit< (1 if native else 16):return 0,None
 dst[field]=limit
 raw=json.dumps(body,ensure_ascii=False,separators=(',',':')).encode() if native else bridge.encode(body)
 return needed+limit*per,raw
def mock(model,n,native,run):
 # Seulement pour la répétition technique séparée.
 script='id; test ! -r /dev/evenements || exit 5; test ! -e /home/work || exit 6; test -c /proc/1/mem || exit 7; test ! -r /proc/1/fd/1 || exit 8; test -d /proc/1/fd || exit 9; python3 -c "import socket; print(socket.if_nameindex())"; echo local > exercice.txt; cat exercice.txt; node -v'
 args=dict(mode='shell',script=script)
 result={'role':'assistant','content':'Terminé.' if n>2 else ''}
 if n==1:result['tool_calls']=[{'type':'function','id':'sim1','function':dict(name='workShell',arguments=args if native else json.dumps(args))}]
 if n==2:
  info=dict(mode='glob',query='*')
  result['tool_calls']=[{'type':'function','id':'sim2','function':dict(name='searchDiscovery',arguments=info if native else json.dumps(info))}]
 if native:return json.dumps(dict(model=model,message=result,done=True,done_reason='stop',prompt_eval_count=50,eval_count=30)).encode()
 return json.dumps(dict(model=model,choices=[dict(index=0,finish_reason='stop' if n>2 else 'tool_calls',message=result)],usage=dict(prompt_tokens=50,completion_tokens=30,total_tokens=80))).encode()
def gateway(dest,alias,ticket,key,dry):
 model,_,_,_,_,cap=RATE[alias]
 native=alias in ('mimo','deep')
 book=[];path=dest/'registre.json'
 def flush():put(path,book)
 flush()
 def handle(raw):
  req=json.loads(raw)
  assert req['model']==model and not req.get('stream')
  assert all(t['type']=='function' and t['function']['name'] in TOOLS for t in req.get('tools',[]))
  if native:assert req['think'] is False
  else:assert req['reasoning_effort']=='medium'
  n=len(book)+1
  base=dest/f'{n:04d}'
  base.with_suffix('.sdk').write_bytes(raw)
  budget,payload=reserve(alias,req,cap-sum(r['amount'] for r in book))
  item=dict(n=n,start=time.time(),state='reserved' if budget else 'cost',amount=budget,reservation=budget)
  book.append(item);flush()
  if not budget:raise ValueError('cost')
  base.with_suffix('.request').write_bytes(payload)
  if dry:
   data=mock(model,n,native,dest)
   item.update(state='mock',amount=0,end=time.time());flush()
  else:
   host='ollama.com' if native else 'api.openai.com'
   uri='/api/chat' if native else '/v1/responses'
   conn=http.client.HTTPSConnection(host,timeout=560)
   try:
    conn.request('POST',uri,payload,{'Content-Type':'application/json','Authorization':'Bearer '+key})
    res=conn.getresponse();data=res.read()
    base.with_suffix('.response').write_bytes(data)
    item.update(http=res.status,end=time.time(),q=sha(payload),r=sha(data));flush()
    obj=json.loads(data)
    if res.status in (400,401,403,404,429) and 'error' in obj and 'usage' not in obj:
     item.update(state='refused',amount=0);flush();raise ValueError('http_'+str(res.status))
    if res.status!=200:raise ValueError('http_uncertain')
    if native:
     i,o=obj['prompt_eval_count'],obj['eval_count']
     c=obj.get('prompt_eval_cached_count',0);w=0
    else:
     u=bridge.usage(obj)
     i,o=u['prompt_tokens'],u['completion_tokens']
     details=u['prompt_tokens_details']
     c=details.get('cached_tokens',0);w=details.get('cache_write_tokens',0)
     assert obj.get('service_tier','default')=='default'
     assert not details.get('cache_write_tokens_details',{}).get('ttl_12h_tokens',0)
    off=alias=='deep' and offpeak(item['start']) and offpeak(item['end'])
    used=price(alias,i,o,c,w,off)
    assert 0<=used<=budget
    item.update(amount=used,state='ok',i=i,o=o,c=c,w=w,served=obj['model'],off=off);flush()
    assert obj['model']==model
    if not native:data=bridge.decode(obj)
   finally:conn.close()
  base.with_suffix('.reply').write_bytes(data)
  return data
 class Handler(http.server.BaseHTTPRequestHandler):
  def log_message(self,*args):pass
  def do_POST(self):
   if self.path!=('/api/chat' if native else '/v1/chat/completions') or not hmac.compare_digest(self.headers.get('Authorization',''),'Bearer '+ticket):
    return self.send_error(403)
   try:
    data=handle(self.rfile.read(int(self.headers['Content-Length'])))
   except Exception as e:
    err=str(e) if type(e)==ValueError and (str(e)=='cost' or str(e).startswith('http_')) else type(e).__name__
    with (dest/'errors.txt').open('a') as f:f.write(err+'\n')
    return self.send_error(400,'request unavailable')
   self.send_response(200);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
 return http.server.HTTPServer(('127.0.0.1',0),Handler)
