"""Essai de canaux uniquement, sous unshare -n. Aucun secret ni réseau distant."""
import os,subprocess,http.server,socket,json,pty,select,time,tempfile,threading
from pathlib import Path
root=Path(__file__).resolve().parent
goal="Affiche le mot quai."
class Fake(http.server.BaseHTTPRequestHandler):
 def log_message(self,*a):pass
 def do_POST(self):
  print(self.path)
  assert self.path in ['/api/chat','/v1/chat/completions']
  obj=json.loads(self.rfile.read(int(self.headers['content-length'])))
  calls.append(dict(path=self.path,payload=obj))
  assert any(goal in m['content'] for m in obj['messages'])
  data=json.dumps(dict(model=obj['model'],message=dict(role='assistant',content='quai-valide'),done=True,done_reason='stop',prompt_eval_count=40,eval_count=4)).encode()+b'\n'
  if self.path=='/v1/chat/completions':
   data=json.dumps(dict(model=obj['model'],choices=[dict(index=0,message=dict(role='assistant',content='quai-valide'),finish_reason='stop')],usage=dict(prompt_tokens=40,completion_tokens=4,total_tokens=44))).encode()
  if obj.get('stream') and self.path=='/v1/chat/completions':
   data=b''.join(b'data: '+json.dumps(dict(model=obj['model'],choices=[dict(index=0,delta=chunk,finish_reason=reason)])).encode()+b'\n\n' for chunk,reason in [(dict(role='assistant',content='quai-valide'),None),({},'stop')])+b'data: [DONE]\n\n'
  self.send_response(200)
  self.send_header('Content-Type','text/event-stream' if obj.get('stream') else 'application/json')
  self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
def test(channel,d):
 args=[root/'bin'/('interface_'+channel)]
 env=dict(PATH='/usr/bin:/bin',HOME=d,LANG='C.UTF-8',NO_COLOR='1',TERM='dumb')
 if channel=='cli':
  p=subprocess.run([*args,'--prompt',goal],cwd=d,env=env,capture_output=True,timeout=20)
  return p.returncode,p.stdout+p.stderr
 master,slave=pty.openpty()
 p=subprocess.Popen(args,cwd=d,env=env,stdin=slave,stdout=slave,stderr=slave)
 os.close(slave)
 data=b'';sent=0;end=time.monotonic()+25
 try:
  while time.monotonic()<end:
   if select.select([master],[],[],0.1)[0]:
    try: chunk=os.read(master,65536)
    except OSError:break
    if not chunk:break
    data+=chunk
    if data.count(b'User: ')>sent and sent<2:
     os.write(master,([goal,'/quit'][sent]+'\n').encode());sent+=1
   if p.poll() is not None:break
  p.wait(timeout=2)
  return p.returncode,data
 finally:
  os.close(master)
  if p.poll() is None:p.kill();p.wait()
if __name__=='__main__':
 assert [n for i,n in socket.if_nameindex()]==['lo']
 subprocess.run(['/usr/sbin/ip','link','set','lo','up'],check=True)
 with http.server.HTTPServer(('127.0.0.1',11434),Fake) as server:
  threading.Thread(target=server.serve_forever,daemon=True).start()
  for channel in ['cli','tui']:
   with tempfile.TemporaryDirectory() as d:
    calls=[]
    rc,data=test(channel,d)
    print(channel,rc,len(calls),data[-300:])
    assert rc==0 and len(calls)==1 and b'quai-valide' in data
    (root/'qa'/('interface_'+channel+'.json')).write_text(json.dumps(dict(goal=goal,requests=calls,output=data.decode(errors='replace'),rc=rc),ensure_ascii=False,indent=2))
  server.shutdown()
