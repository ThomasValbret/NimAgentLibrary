"""Explicit qualification on the existing local Ollama; never used by CI.
Reuses the original SQLite campaign ledger, including its unknown reservation.
"""
import argparse
import hashlib
import http.client
import http.server
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
from sdk_local_campaign import Gate, local_request
from sdk_acceptance import ROOT, run
from sdk_installation_acceptance import marked_block


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run-local',action='store_true')
    parser.add_argument('--workspace',type=Path)
    parser.add_argument('--documented',action='store_true',help='Also compile/run the literal guide program on the installed package')
    parser.add_argument('--report',type=Path,default=ROOT/'build/cli-live-evidence.json')
    args=parser.parse_args()
    if not args.run_local: raise SystemExit('No inference. Explicit --run-local is required.')
    gate=Gate(str(ROOT/'build/sdk-live-campaign.sqlite'))
    original=gate.records()
    assert len(original)>=4 and original[2]['status']=='reserved_unknown', 'Original campaign ledger must be retained'
    models={m['name']:m for m in local_request('GET','/api/tags')['models']}
    allowed={'llama3.2':'llama3.2:latest','qwen2.5-coder:3b':'qwen2.5-coder:3b'}
    preflight={}
    for key,name in allowed.items():
        meta=models[name]
        assert meta['size']>0 and meta['details']['format']=='gguf'
        assert not meta.get('remote_model') and not meta.get('remote_host')
        show=local_request('POST','/api/show',{'model':key})
        assert 'tools' in show['capabilities']
        preflight[key]={'digest':meta['digest'],'bytes':meta['size'],'capabilities':show['capabilities']}
    workspace=args.workspace or Path(tempfile.mkdtemp(prefix='nimagent-cli-real-'))
    workspace.mkdir(exist_ok=True)
    assert workspace.is_relative_to(Path(tempfile.gettempdir())) and workspace.name.startswith('nimagent-cli-real-')
    wire=[]
    class Proxy(http.server.BaseHTTPRequestHandler):
        def log_message(self,*_):pass
        def do_POST(self):
            reservation=None
            conn=None
            row={}
            try:
                assert self.path in ['/api/chat','/v1/chat/completions']
                size=int(self.headers['Content-Length']);assert 0<size<=8192
                raw=self.rfile.read(size);body=json.loads(raw)
                assert body['model'] in allowed and not body.get('stream',False)
                output=body.get('options',{}).get('num_predict') if self.path=='/api/chat' else body.get('max_tokens')
                assert type(output) is int and 0<output<=2048
                if self.path=='/api/chat' and 'num_ctx' in body['options']:assert body['options']['num_ctx']<=8192
                meta={m['name']:m for m in local_request('GET','/api/tags')['models']}[allowed[body['model']]]
                assert meta['digest']==preflight[body['model']]['digest'] and not meta.get('remote_host') and not meta.get('remote_model')
                digest=hashlib.sha1(raw).hexdigest().upper()
                reservation=gate.reserve(self.path,body['model'],digest,size,output,0.0)
                row={'reservation':reservation,'path':self.path,'request_sha1':digest,'request':body,'outcome':'reserved_unknown'}
                wire.append(row)
                conn=http.client.HTTPConnection('127.0.0.1',11434,timeout=185)
                conn.request('POST',self.path,body=raw,headers={'Content-Type':'application/json'})
                reply=conn.getresponse();response=reply.read();parsed=json.loads(response)
                usage=parsed.get('usage')
                if usage is None and 'eval_count' in parsed:usage={'input_tokens':parsed.get('prompt_eval_count'),'output_tokens':parsed.get('eval_count'),'cached_input_tokens':parsed.get('prompt_eval_cached_count')}
                gate.finish(reservation,'returned',reply.status,usage)
                row.update(response=parsed,http_code=reply.status,returned_usage=usage,outcome='returned')
                self.send_response(reply.status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(response)));self.end_headers();self.wfile.write(response)
            except Exception as error:
                # Never release a reservation, even if forwarding or response delivery failed.
                row['error']=type(error).__name__
                if reservation is None:wire.append({'not_forwarded':True,'error':type(error).__name__})
                self.send_response(502);self.end_headers()
            finally:
                if conn:conn.close()
    server=http.server.ThreadingHTTPServer(('127.0.0.1',0),Proxy)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    env=os.environ.copy()
    for key in list(env):
        if key.endswith('API_KEY') or key.startswith('NIMAGENT_COSTS_'):env.pop(key)
    env['OLLAMA_HOST']=env['NIMAGENT_QUALIFICATION_URL']=f'http://127.0.0.1:{server.server_port}'
    env['NIMAGENT_QUALIFICATION_DATA']=str(workspace/'session')
    rev=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip()
    evidence={'sdk_commit':rev,'preflight':preflight,'server':local_request('GET','/api/version'),
        'workspace':str(workspace),'previous_attempts':len(original),'qualification':'incomplete',
        'real_providers':1,'real_service':'local Ollama','price_basis':'local GGUF, no API service fee; hardware cost not measured'}
    try:
        source=workspace/'source'
        run(['git','clone','--no-hardlinks','--no-checkout',str(ROOT),str(source)],workspace,env)
        run(['git','-C',str(source),'checkout','--detach',rev],workspace,env)
        packages=workspace/'packages'
        run(['nimble',f'--nimbleDir:{packages}','-y','install'],source,env)
        consumer=workspace/'consumer';consumer.mkdir()
        shutil.copy2(source/'tests/consumers/sdk_live/qualify.nim',consumer/'qualify.nim')
        assert not (consumer/'config.nims').exists()
        binary=consumer/'qualify'
        run(['nim','c','--hints:off',f'--nimblePath:{packages/"pkgs2"}','--nimcache:cache',f'-o:{binary}','qualify.nim'],consumer,env)
        stages=[]
        for mode in ['seed','resume']:
            result=subprocess.run([str(binary),mode],cwd=consumer,env=env,text=True,capture_output=True,timeout=420)
            evidence[mode+'_stdout']=result.stdout;evidence[mode+'_stderr']=result.stderr
            assert result.returncode==0, (mode,result.stdout,result.stderr)
            stages.append(json.loads(next(line[len('QUALIFICATION '):] for line in result.stdout.splitlines() if line.startswith('QUALIFICATION '))))
        evidence['stages']=stages
        assert stages[0]['session_id']==stages[1]['session_id']
        assert stages[1]['reserved_before']==stages[0]['reserved_after']
        assert any(m['role']=='tool' and m['content']=='42' for row in wire for m in row['request']['messages'])
        if args.documented:
            program=marked_block((ROOT/'docs/getting_started.md').read_text(),'sdk-consumer-program','nim')
            (consumer/'documented.nim').write_text(program)
            run(['nim','c','--hints:off',f'--nimblePath:{packages/"pkgs2"}','--nimcache:cache-guide','-o:documented','documented.nim'],consumer,env)
            output=run([str(consumer/'documented')],consumer,env)
            assert 'Tool result: 42' in output, output
            evidence['literal_guide']={'compiled_and_executed':True,'stdout':output,
                'sdk_capture':'not enabled by the literal guide; proxy wire/usage recorded separately'}
        evidence['qualification']='PASS'
    except Exception as error:
        evidence['failure']=str(error)[-3500:]
        raise
    finally:
        server.shutdown()
        evidence['wire']=wire
        evidence['aggregate_attempts']=gate.records()
        evidence['remaining_posts']=20-len(gate.records())
        evidence['reserved_usd']=sum(row['reserved_usd'] for row in gate.records())
        evidence['unresolved']=sum(row['status']!='returned' for row in gate.records())
        cap=workspace/'session/exchanges.jsonl'
        evidence['captures']=[json.loads(line) for line in cap.read_text().splitlines()] if cap.exists() else []
        args.report.parent.mkdir(exist_ok=True)
        args.report.write_text(json.dumps(evidence,indent=2)+'\n')
        print('Real qualification:',evidence['qualification'],'aggregate posts',len(gate.records()),'remaining',evidence['remaining_posts'],'unresolved',evidence['unresolved'],flush=True)


if __name__=='__main__':main()
