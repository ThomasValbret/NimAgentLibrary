"""Installed public CLI regression: real exit status/streams and PTY model identifiers."""
import argparse
import hashlib
import http.server
import json
import os
from pathlib import Path
import re
import select
import shutil
import subprocess
import tempfile
import threading
import time
from local_nimble import local_nimble

from sdk_acceptance import ROOT, run
from sdk_convergence_acceptance import ProtocolFixture, terminal_session


class ControlledFixture(ProtocolFixture):
    def do_POST(self):
        if not self.path.startswith('/controlled/'):
            return super().do_POST()
        request = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.server.control_requests.append({'path': self.path, 'body': request})
        messages = request['messages']
        prompt = next(m['content'] for m in reversed(messages) if m['role'] == 'user')
        tool = {'id': 'requested-read', 'type': 'function',
                'function': {'name': 'readNote', 'arguments': '{}'}}
        if prompt == 'read note' and messages[-1]['role'] != 'tool':
            message = {'tool_calls': [tool]}
            finish = 'tool_calls'
        elif prompt == 'read note':
            message = {'content': 'CLI-FRAGMENT-42'}
            finish = 'stop'
        elif prompt == 'recall note':
            message = {'content': 'resumed-42'}
            finish = 'stop'
        else:
            message = {'content': 'model=' + request['model']}
            finish = 'stop'

        # Only the read-note final stream is deliberately held open for the
        # callback timing test. Ordinary model queries must return their own text.
        if not request.get('stream') or prompt != 'read note':
            self.respond_completion(request, {'role': 'assistant', **message}, finish)
            return

        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.send_header('Transfer-Encoding', 'chunked')
        self.end_headers()

        def chunk(line):
            data = ('data: ' + line + '\n\n').encode()
            self.wfile.write(f'{len(data):x}\r\n'.encode() + data + b'\r\n')
            self.wfile.flush()

        def frame(delta, reason=None):
            chunk(json.dumps({'choices': [{'index': 0, 'delta': delta, 'finish_reason': reason}]}))

        if finish == 'tool_calls':
            frame({'tool_calls': [{'index': 0, **tool}]})
        else:
            frame({'content': 'CLI-FRAGMENT-'})
            # Allow the driver to observe the real CLI callback before completing the response.
            if not self.server.finish_fragment.wait(6):
                return
            frame({'content': '42'})
        frame({}, finish)
        chunk('[DONE]')
        self.wfile.write(b'0\r\n\r\n')
        self.wfile.flush()


def state(stderr):
    return json.loads(next(s.removeprefix('HOST ') for s in stderr.splitlines() if s.startswith('HOST ')))


def exercise_controls(compile_consumer, consumer, env, server, evidence):
    fixed = compile_consumer('fixed', ['-d:nimagentProfile=cli', '-d:fixedControl'], 'controlled.nim')
    dynamic = compile_consumer('dynamic', ['-d:nimagentProfile=cli'], 'controlled.nim')
    root = consumer / 'workspace'
    root.mkdir()
    original = b'host evidence 42\n'
    (root / 'note.txt').write_bytes(original)
    endpoint = f'http://127.0.0.1:{server.server_port}/controlled/v1'
    env = dict(env, NIMAGENT_CONTROL_ROOT=str(root), NIMAGENT_CONTROL_ENDPOINT=endpoint)
    server.control_requests = []
    server.finish_fragment = threading.Event()
    requests = server.control_requests

    def invoke(exe, args, code=0):
        result = subprocess.run([str(exe), *args], cwd=consumer, env=env, text=True,
                                capture_output=True, timeout=15)
        assert result.returncode == code, (args, result)
        host = state(result.stderr)
        assert host['provider'] == 'OpenAICompatible' and host['endpoint'] == endpoint, host
        assert host['security'] and host['toolLevel'] == 'secStandard' and host['workspace'] == str(root), host
        return result

    fixed_help = invoke(fixed, ['--help']).stdout
    dynamic_help = invoke(dynamic, ['--help']).stdout
    assert '--model' not in fixed_help and '--model' in dynamic_help, (fixed_help, dynamic_help)
    assert all(flag not in fixed_help + dynamic_help for flag in
               ['--provider', '--base-url', '--security', '--no-security', '--workspace']), (fixed_help, dynamic_help)
    forbidden = [(fixed, ['--model=host-second']), (dynamic, ['--model=unlisted']),
                 (dynamic, ['--provider=ollama']), (fixed, ['--no-security']),
                 (dynamic, ['--workspace=/']), (dynamic, ['--base-url=' + endpoint + '/other'])]
    override = consumer / 'overrides.json'
    override.write_text(json.dumps({'model': 'host-second', 'security': False}))
    forbidden.append((dynamic, ['--config', str(override)]))
    tool_override = consumer / 'permissions.json'
    tool_override.write_text(json.dumps({'toolSecurity': {'readNote': 'secNone'}}))
    forbidden.append((dynamic, ['--config', str(tool_override)]))
    for exe, args in forbidden:
        result = invoke(exe, args + ['--prompt', 'refused'], code=64)
        assert 'CLI configuration:' in result.stderr and state(result.stderr)['model'] == 'host-default', result
    assert not requests, requests

    allowed = invoke(dynamic, ['--model', 'host-second', 'which model'])
    assert allowed.stdout.strip() == 'model=host-second' and len(requests) == 1, allowed
    assert requests[-1]['body']['model'] == 'host-second'
    fixed_chat = terminal_session(fixed, '-i', ['/help', '/model host-second', 'which model', '/quit'], consumer, env)
    assert 'Configuration refused:' in fixed_chat and 'model=host-default' in fixed_chat, fixed_chat
    # Ignore terminal echo of the deliberate forbidden command after the help display.
    assert '/model' not in fixed_chat.split('/model host-second', 1)[0], fixed_chat
    dynamic_chat = terminal_session(dynamic, '-i', ['/model host-second', '/model unlisted',
        '/config {"security":false}', 'which model', '/quit'], consumer, env)
    assert dynamic_chat.count('Configuration refused:') >= 2 and 'model=host-second' in dynamic_chat, dynamic_chat
    assert [r['body']['model'] for r in requests] == ['host-second', 'host-default', 'host-second']
    assert state(dynamic_chat)['security'] and state(fixed_chat)['model'] == 'host-default'

    env['NIMAGENT_CONTROL_SESSION'] = str(consumer / 'session')
    p = subprocess.Popen([str(fixed), '--stream', '--prompt', 'read note'], cwd=consumer, env=env,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    seen = b''
    deadline = time.monotonic() + 10
    try:
        while b'CLI-FRAGMENT-' not in seen:
            timeout = deadline - time.monotonic()
            assert timeout > 0 and select.select([p.stderr], [], [], timeout)[0], seen
            part = os.read(p.stderr.fileno(), 8192)
            assert part, seen
            seen += part
        assert b'rsCompleted' not in seen and b'readNote' in seen, seen
        assert not select.select([p.stdout], [], [], 0)[0], 'final stdout before stream completion'
        server.finish_fragment.set()
        stdout, tail = p.communicate(timeout=10)
    finally:
        server.finish_fragment.set()
        if p.poll() is None:
            p.kill()
            p.wait()
    err = (seen + tail).decode()
    assert p.returncode == 0 and stdout == b'CLI-FRAGMENT-42\n' and 'rsCompleted' in err, (stdout, err)
    started = re.findall(r'Tool readNote jekToolStarted \[run=(\S+) action=([^\]]+)\]', err)
    terminal = re.findall(r'rsCompleted .*\[run=([^\]]+)\]', err)
    assert len(started) == 1 and terminal == [started[0][0]], err
    first = state(err)
    assert first['previousPosts'] == 0 and first['posts'] == 2, first
    resumed = invoke(fixed, ['--prompt', 'recall note'])
    second = state(resumed.stderr)
    assert resumed.stdout.strip() == 'resumed-42' and second['session'] == first['session']
    next_terminal = re.findall(r'rsCompleted .*\[run=([^\]]+)\]', resumed.stderr)
    assert len(next_terminal) == 1 and next_terminal != terminal, resumed.stderr
    assert first['pid'] != second['pid'] and second['previousPosts'] == 2 and second['posts'] == 3
    assert len(requests) == 6 and all(r['path'] == '/controlled/v1/chat/completions' for r in requests)
    assert [bool(r['body'].get('stream')) for r in requests[-3:]] == [True, True, False]
    for r in requests:
        assert [t['function']['name'] for t in r['body']['tools']] == ['readNote'], r
    for r in requests[-2:]:
        replies = [m for m in r['body']['messages'] if m['role'] == 'tool']
        assert len(replies) == 1 and replies[0]['content'].encode() == original, replies
    assert (root / 'note.txt').read_bytes() == original
    evidence['controlled'] = {'fixed': fixed_help, 'dynamic': dynamic_help, 'refused': len(forbidden),
                              'pidA': first['pid'], 'pidB': second['pid'], 'postsA': first['posts'],
                              'postsAfterResume': second['posts'], 'loopbackPosts': len(requests)}
    print('CONTROL fixed/dynamic: refused startup and PTY mutations, selected model, live fragment, real tool, durable reopen', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline', action='store_true')
    args = parser.parse_args()
    env = os.environ.copy()
    for key in list(env):
        if key == 'NIMAGENT_SRC' or key.endswith('API_KEY') or key.startswith('NIMAGENT_COSTS_'): env.pop(key)
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), ControlledFixture)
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
            sources = ROOT / 'tests/consumers/sdk_cli'
            for source in sources.glob('*.nim'):
                shutil.copy2(source, consumer / source.name)
            source_hashes = {p.relative_to(ROOT / 'src'): hashlib.sha256(p.read_bytes()).digest()
                             for p in (ROOT / 'src').rglob('*.nim')}
            run([*local_nimble(packages), '-y', 'install'], ROOT, env)
            packages_found = list((packages / "pkgs2").glob("nimagent-*/nimagent.nim"))
            assert len(packages_found) == 1 and not consumer.is_relative_to(ROOT)
            installed = packages_found[0].parent
            evidence["installed_package"] = installed.name
            def compile(name, flags, source='main.nim'):
                binary = consumer/name
                log = run(['nim','c','--processing:filenames','--listFullPaths:on',
                           f'--nimblePath:{packages/"pkgs2"}',f'--nimcache:cache-{name}',
                           *flags,f'-o:{binary}',source], consumer, env)
                modules = {Path(p) for p in re.findall(r'import: (.+?\.nim) \[Processing\]', log)}
                sdk = {p for p in modules if p.is_relative_to(installed)}
                assert installed / 'nimagent/cli/agentcli.nim' in sdk, log
                assert not any(p.is_relative_to(ROOT) for p in modules), modules
                assert all(hashlib.sha256(p.read_bytes()).digest() == source_hashes[p.relative_to(installed)]
                           for p in sdk)
                evidence.setdefault('builds', []).append({'name': name, 'source': source,
                    'source_sha256': hashlib.sha256((consumer/source).read_bytes()).hexdigest(),
                    'sdk_modules': len(sdk)})
                return binary
            binary = compile('cli', ['-d:nimagentProfile=cli'] + (['-d:legacyCli'] if args.baseline else []))
            for scenario, code, status in [('completed',0,'rsCompleted'),('partial',2,'rsPartial'),
                ('blocked',3,'rsBlocked'),('suspended',4,'rsSuspended'),('failure',1,'rsFailed'),('tool-error',4,'rsSuspended')]:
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
                    if scenario == 'tool-error': assert 'asStartedIndeterminate' in result.stderr and 'tool_outcome_unknown' in result.stderr
                    if scenario in ['failure','blocked','suspended','tool-error']: assert not result.stdout, result.stdout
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
                exercise_controls(compile, consumer, env, server, evidence)
            target=ROOT/'build'/('cli-before.json' if args.baseline else 'cli-after.json')
            target.parent.mkdir(exist_ok=True)
            target.write_text(json.dumps(evidence,indent=2)+'\n')
            print('PASS CLI evidence:',target,flush=True)
    finally:
        server.shutdown();server.server_close()


if __name__=='__main__':main()
