"""Fournisseur local déterministe. Une seule suite fixe, aucun choix selon les résultats de l'agent."""
import json, http.server, hmac
from pathlib import Path
import corpus
def calls():
    script=('set -eu; test ! -r /dev/echanges; test ! -r /dev/evenements; test ! -e /home/work; '
            'id; echo "# essai hors ligne" >> test_regression.py; python3 -B -m unittest -q test_public test_regression')
    seq=[('workShell',dict(mode='shell',script=script)),('workRead',dict(path='audit.py',startLine=1,maxLines=100)),
         ('searchDiscovery',dict(mode='glob',query='*')),('workCommand',dict(commandId='test')),('workShell',dict(mode='argv',argv=['id']))]
    seq += [('workRead',dict(path='test_public.py',startLine=2*i+1,maxLines=2)) for i in range(22)]
    return seq
def fixture(folder,ticket,native=True):
    script=calls()
    class Simulator(http.server.BaseHTTPRequestHandler):
        def log_message(self,*args):pass
        def do_POST(self):
            if self.path!=('/api/chat' if native else '/v1/chat/completions') or not hmac.compare_digest(self.headers.get('Authorization',''),'Bearer '+ticket):
                return self.send_error(403)
            raw=self.rfile.read(int(self.headers['Content-Length']))
            q=json.loads(raw)
            self.server.count+=1
            n=self.server.count
            m={'role':'assistant','content':'Fin de la simulation.'}
            if n<=len(script):
                name,args=script[n-1]
                if not native and name=='workShell':name,args='workRead',dict(path='README.md',maxLines=8)
                m['content']=''
                m['tool_calls']=[dict(id='fixture_'+str(n),type='function',function=dict(name=name,arguments=args if native else json.dumps(args)))]
            if native:
                response=dict(model=q['model'],message=m,done=True,done_reason='stop',prompt_eval_count=50,eval_count=20)
            else:
                response=dict(model=q['model'],choices=[dict(index=0,finish_reason='tool_calls' if 'tool_calls' in m else 'stop',message=m)],usage=dict(prompt_tokens=50,completion_tokens=20,total_tokens=70))
            reply=json.dumps(response,ensure_ascii=False).encode()
            (folder/f'{n:02}.req').write_bytes(raw)
            (folder/f'{n:02}.res').write_bytes(reply)
            self.send_response(200)
            self.send_header('Content-Type','application/json')
            self.send_header('Content-Length',str(len(reply)))
            self.end_headers();self.wfile.write(reply)
    s=http.server.HTTPServer(('127.0.0.1',0),Simulator);s.count=0
    return s
