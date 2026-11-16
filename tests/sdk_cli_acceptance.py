"""Installed public CLI regression: real exit status/streams and PTY model identifiers."""
import argparse
import http.server
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
from sdk_acceptance import ROOT, run
from sdk_convergence_acceptance import ProtocolFixture, terminal_session


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline', action='store_true')
    args = parser.parse_args()
    env = os.environ.copy()
    for key in list(env):
        if key.endswith('API_KEY') or key.startswith('NIMAGENT_COSTS_'): env.pop(key)
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), ProtocolFixture)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    env['NIMAGENT_FIXTURE_URL'] = f'http://127.0.0.1:{server.server_port}/v1'
    env['OLLAMA_HOST'] = f'http://127.0.0.1:{server.server_port}'
    evidence = {'baseline': args.baseline, 'processes': [], 'pty': [], 'real_inference_posts': 0}
    try:
        with tempfile.TemporaryDirectory(prefix='nimagent-cli-') as temp:
            folder = Path(temp)
            packages = folder / 'packages'
            consumer = folder / 'consumer'
            consumer.mkdir()
            shutil.copy2(ROOT/'tests/consumers/sdk_cli/main.nim', consumer/'main.nim')
            run(['nimble', f'--nimbleDir:{packages}', '-y', 'install'], ROOT, env)
            def compile(name, flags):
                binary = consumer/name
                run(['nim','c','--hints:off',f'--nimblePath:{packages/"pkgs2"}',f'--nimcache:cache-{name}',
                     *flags,f'-o:{binary}','main.nim'], consumer, env)
                return binary
            binary = compile('cli', ['-d:nimagentProfile=cli'] + (['-d:legacyCli'] if args.baseline else []))
            for scenario, code, status in [('completed',0,'rsCompleted'),('partial',2,'rsPartial'),
                ('blocked',3,'rsBlocked'),('suspended',4,'rsSuspended'),('failure',1,'rsFailed'),('tool-error',0,'rsCompleted')]:
                env['NIMAGENT_CLI_CASE'] = scenario
                result = subprocess.run([str(binary),'--prompt','calculate'], cwd=consumer, env=env,
                    text=True, capture_output=True, timeout=15)
                evidence['processes'].append({'scenario':scenario,'exit':result.returncode,'stdout':result.stdout,'stderr':result.stderr})
                if not args.baseline:
                    assert result.returncode == code, evidence['processes'][-1]
                    assert status in result.stderr and status not in result.stdout, evidence['processes'][-1]
                    assert '[INFO]' not in result.stdout and '[ERROR]' not in result.stdout, result.stdout
                    if scenario == 'completed': assert result.stdout == '42\n', result.stdout
                    if scenario == 'partial': assert result.stdout == 'partial\n' and 'output_truncated' in result.stderr
                    if scenario == 'tool-error': assert 'asFailed' in result.stderr and 'rsCompleted' in result.stderr
                    if scenario in ['failure','blocked','suspended']: assert not result.stdout, result.stdout
                print('PROCESS',scenario,result.returncode,flush=True)
            if not args.baseline:
                config_error=subprocess.run([str(binary),'--config','/definitely/missing/cli.json','--prompt','calculate'],cwd=consumer,env=env,text=True,capture_output=True,timeout=5)
                assert config_error.returncode==64 and not config_error.stdout and 'Configuration file not found' in config_error.stderr, config_error
                evidence['configuration']={'exit':config_error.returncode,'stderr':config_error.stderr}
            env['NIMAGENT_CLI_CASE'] = 'model'
            if args.baseline:
                lines=['/model qwen2.5-coder:3b','/quit']
            else:
                lines=['/model qwen2.5-coder:3b','/model ollama:qwen2.5-coder:7b','/model -- openai:literal-tag','/quit']
            transcript=terminal_session(binary,'-i',lines,consumer,env)
            evidence['pty'].append({'mode':'model','transcript':transcript})
            if not args.baseline:
                assert 'Active: Ollama:qwen2.5-coder:3b' in transcript and '"model":"openai:literal-tag"' in transcript, transcript
                for scenario in ['model-provider-lock','model-lock']:
                    env['NIMAGENT_CLI_CASE']=scenario
                    transcript=terminal_session(binary,'-i',['/model qwen2.5-coder:3b','/model openai:other','/quit'],consumer,env)
                    evidence['pty'].append({'mode':scenario,'transcript':transcript})
                    expected='qwen2.5-coder:3b' if scenario=='model-provider-lock' else 'qwen2.5-coder:7b'
                    assert f'"model":"{expected}"' in transcript and 'Configuration refused:' in transcript, transcript
                selected=compile('selected',['-d:nimagentProfile=ollama','-d:withCli'])
                env['NIMAGENT_CLI_CASE']='model'
                transcript=terminal_session(selected,'-i',['/model openai:other','/quit'],consumer,env)
                assert 'adapter is absent' in transcript and '"model":"qwen2.5-coder:7b"' in transcript, transcript
                evidence['pty'].append({'mode':'absent-adapter','transcript':transcript})
                compile('legacy',['-d:nimagentProfile=cli','-d:legacyCli'])
            target=ROOT/'build'/('cli-before.json' if args.baseline else 'cli-after.json')
            target.parent.mkdir(exist_ok=True)
            target.write_text(json.dumps(evidence,indent=2)+'\n')
            print('PASS CLI evidence:',target,flush=True)
    finally:
        server.shutdown();server.server_close()


if __name__=='__main__':main()
