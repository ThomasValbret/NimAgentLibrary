"""Structural preflight of an installed wave3_real consumer; zero model calls.

The HTTP fixture returns a labelled constant, never a real-case expected answer.
Run before local inference to catch usage/provenance/budget errors in the bench.
"""
import argparse
import http.server
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading


def probe(consumer, report):
    checker = Path(__file__).resolve().parents[2] / 'wave3_verify.py'
    spec = importlib.util.spec_from_file_location('independent_checker', checker)
    verify = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(verify)
    wire = []

    class Fake(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_POST(self):
            assert self.path == '/api/chat'
            request = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            wire.append(request)
            response = json.dumps({'model': 'llama3.2:latest', 'message': {'role': 'assistant',
                'content': 'Fixture-only finding; no model decision was executed.'}, 'done': True,
                'done_reason': 'stop', 'prompt_eval_count': 2, 'eval_count': 1}).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(response)))
            self.end_headers()
            self.wfile.write(response)

    server = http.server.HTTPServer(('127.0.0.1', 0), Fake)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    proof = {'status': 'failed', 'scope': 'simulated-provider structural preflight; NOT real model qualification',
             'real_model_calls': 0, 'binary_sha256': verify.digest(consumer / 'revision'),
             'consumer_sha256': verify.digest(consumer / 'revision.nim'), 'receipts': {}}
    try:
        with tempfile.TemporaryDirectory(prefix='wave3-independent-consumer-') as folder:
            root = Path(folder) / 'B'
            verify.prepare('B', root)
            env = {key: os.environ[key] for key in ('PATH', 'LD_LIBRARY_PATH') if key in os.environ}
            env.update(WAVE3_URL=f'http://127.0.0.1:{server.server_port}',
                       WAVE3_MCP_SERVER=str(consumer / 'source_server.py'))
            for mode in ('B-seed', 'B-resume', 'B-check-resume'):
                if mode == 'B-resume':
                    verify.revise_b(root)
                receipt = Path(folder) / (mode + '.json')
                completed = subprocess.run([str(consumer / 'revision'), mode, str(root), str(receipt)],
                    cwd=folder, env=env, text=True, capture_output=True, timeout=20)
                proof.setdefault('processes', []).append({'mode': mode, 'exit': completed.returncode,
                    'stdout': completed.stdout, 'stderr': completed.stderr})
                if receipt.exists():
                    proof['receipts'][mode] = json.loads(receipt.read_text())
                assert completed.returncode == 0, (mode, completed.stderr)
            first, second, last = (proof['receipts'][k] for k in ('B-seed', 'B-resume', 'B-check-resume'))
            assert len(wire) == 3
            assert len({first['pid'], second['pid'], last['pid']}) == 3
            assert first['card']['revision'] == second['oldCard']['revision']
            assert second['privateReadDenied'] is True
            assert second['oldState'] == second['derivedStateBefore'] == 'needs_reverification'
            assert second['independentState'] == 'current'
            assert second['casStatus'] == 'applied'
            assert second['correctedCard']['revision'] != first['card']['revision']
            assert second['historicalCard']['text'] == first['card']['text']
            assert second['derivedCardAfter']['state'] == 'needs_reverification'
            assert second['independentCardBefore'] == second['independentCardAfter']
            assert second['child']['parentSessionId'] == second['run']['sessionId']
            assert second['child']['manifest']['sessionId'] == second['child']['sessionId']
            assert second['child']['state'] == 'dcStoppedConfirmed'
            assert first['reservedToolCalls'] == second['reservedToolCalls'] == last['reservedToolCalls'] == 1
            assert last['reservedBefore'] == last['reservedAfter'] == second['run']['reservedPosts']
            assert last['status'] == 'rsCompleted'
            assert all('PRIVATE_FIRST_SESSION_CANARY' not in json.dumps(request) for request in wire)
            proof.update(status='passed', fake_provider_requests=len(wire), checks=[
                'distinct processes and persisted revision', 'scope isolation', 'targeted invalidation',
                'fresh CAS and historical card', 'child correlation and stopped confirmation',
                'parent MCP read inside durable tool ceiling', 'reopen without repeated effect or inference'])
    finally:
        server.shutdown()
        server.server_close()
        thread.join(3)
        proof['wire'] = wire
        report.parent.mkdir(parents=True, exist_ok=True)
        report.write_text(json.dumps(proof, indent=2) + '\n')
    print('PASS installed R consumer structural preflight; 3 fixture responses, 0 real inference')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--consumer', type=Path, required=True,
                        help='External installed consumer directory containing revision binary/source and source_server.py')
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    probe(args.consumer.resolve(strict=True), args.report.resolve())
