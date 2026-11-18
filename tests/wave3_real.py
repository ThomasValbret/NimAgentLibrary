"""Opt-in local qualification. No inference is sent without --run-local.

This campaign guard is test infrastructure, not an SDK monetary guarantee.
It never opens the historical sdk-live-campaign.sqlite ledger.
"""
import argparse
import hashlib
import http.client
import http.server
import json
import os
from pathlib import Path
import signal
import socket
import sqlite3
import subprocess
import tempfile
import traceback
import threading
import time

MODEL = 'llama3.2:latest'
MODEL_DIGEST = 'a80c4f17acd55265feec403c7aef86be0c25983ab279d83f3bcd3abbcb5b8b72'
MAX_REQUESTS = 40
SLOT_SECONDS = 90
DEFAULT_DATA = Path('/opt/NimAgentLibrary-qualification/20261118-wave3')


class CampaignGate:
    """FULL SQLite reservation before forwarding; unknown quarantines campaign."""
    def __init__(self, path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.connect() as db:
            db.execute('PRAGMA journal_mode=WAL')
            db.execute('CREATE TABLE IF NOT EXISTS attempts (id INTEGER PRIMARY KEY, started REAL, request_sha256 TEXT, request_bytes INTEGER, package_sha TEXT, scenario TEXT, status TEXT, elapsed REAL, usage TEXT, response_sha256 TEXT)')

    def connect(self):
        db = sqlite3.connect(self.path, timeout=10, isolation_level=None)
        db.execute('PRAGMA synchronous=FULL')
        return db

    def reserve(self, raw, package_sha, scenario):
        with self.connect() as db:
            db.execute('BEGIN IMMEDIATE')
            count, unknown = db.execute("SELECT COUNT(*), COALESCE(SUM(status='reserved_unknown'),0) FROM attempts").fetchone()
            if count >= MAX_REQUESTS or unknown:
                db.rollback()
                raise ValueError('Campaign exhausted or quarantined by unknown outcome')
            ident = db.execute('INSERT INTO attempts VALUES(NULL,?,?,?,?,?,?,NULL,NULL,NULL)',
                (time.time(), hashlib.sha256(raw).hexdigest(), len(raw), package_sha, scenario, 'reserved_unknown')).lastrowid
            db.commit()
            return ident

    def finish(self, ident, elapsed, raw, usage):
        if elapsed > SLOT_SECONDS:
            raise ValueError('Reservation time exceeded; quarantine retained')
        with self.connect() as db:
            db.execute("UPDATE attempts SET status='returned',elapsed=?,usage=?,response_sha256=? WHERE id=? AND status='reserved_unknown'",
                (elapsed, json.dumps(usage), hashlib.sha256(raw).hexdigest(), ident))

    def records(self):
        with self.connect() as db:
            db.row_factory = sqlite3.Row
            return [dict(row) for row in db.execute('SELECT * FROM attempts ORDER BY id')]


def direct(port, method, route, body=None, timeout=3):
    # Physical loopback socket; ignores proxies, never follows HTTP redirects.
    conn = http.client.HTTPConnection('127.0.0.1', port, timeout=timeout)
    try:
        conn.request(method, route, body=None if body is None else json.dumps(body), headers={'Content-Type': 'application/json'})
        response = conn.getresponse()
        if response.status != 200:
            raise ValueError(f'Local server HTTP {response.status}')
        return json.loads(response.read())
    finally:
        conn.close()


def free_port():
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        return sock.getsockname()[1]


class OwnedOllama:
    def __init__(self, directory, models):
        self.directory = Path(directory)
        self.directory.mkdir(parents=True, exist_ok=True)
        self.port = free_port()
        env = {key: os.environ[key] for key in ['PATH', 'HOME', 'LD_LIBRARY_PATH'] if key in os.environ}
        env.update(OLLAMA_HOST=f'127.0.0.1:{self.port}', OLLAMA_MODELS=str(models), OLLAMA_NO_CLOUD='1', OLLAMA_NUM_PARALLEL='1', OLLAMA_MAX_LOADED_MODELS='1', OLLAMA_KEEP_ALIVE='10m')
        self.stop_lock = threading.Lock()
        self.stopped = False
        self.stop_error = None
        self.log = open(self.directory / 'ollama.log', 'ab')
        self.process = subprocess.Popen(['/usr/local/bin/ollama', 'serve'], env=env, stdout=self.log, stderr=subprocess.STDOUT, start_new_session=True)
        for _ in range(100):
            if self.process.poll() is not None:
                raise RuntimeError('Owned Ollama failed; inspect private log')
            try:
                self.version = direct(self.port, 'GET', '/api/version')['version']
                self.metadata = next(item for item in direct(self.port, 'GET', '/api/tags')['models'] if item['name'] == MODEL)
                assert self.metadata['digest'] == MODEL_DIGEST and self.metadata['details']['format'] == 'gguf'
                assert not self.metadata.get('remote_host') and not self.metadata.get('remote_model')
                break
            except (OSError, ValueError, StopIteration):
                time.sleep(.1)
        else:
            self.stop()
            raise RuntimeError('Owned Ollama readiness failed')

    def stop(self):
        with self.stop_lock:
            if self.stopped:
                return
            started = time.monotonic()
            try:
                os.killpg(self.process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                self.process.wait(timeout=.5)
            except subprocess.TimeoutExpired:
                pass
            try:
                os.killpg(self.process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            self.process.wait(timeout=1)
            while True:
                live = []
                for item in Path('/proc').iterdir():
                    if not item.name.isdigit():
                        continue
                    try:
                        fields = (item / 'stat').read_text().split(') ', 1)[1].split()
                        if int(fields[2]) == self.process.pid and fields[0] != 'Z':
                            live.append(int(item.name))
                    except (OSError, ValueError, IndexError):
                        pass
                if not live:
                    self.stopped = True
                    self.log.close()
                    return
                if time.monotonic() - started >= 3:
                    self.stop_error = f'Owned group still active: {live}'
                    raise RuntimeError(self.stop_error)
                time.sleep(.02)


def durable_jsonline(path, row):
    with open(path, 'a', encoding='utf-8') as stream:
        stream.write(json.dumps(row, sort_keys=True) + '\n')
        stream.flush()
        os.fsync(stream.fileno())


def make_proxy(gate, owned, evidence, package_sha, scenario):
    class Proxy(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_POST(self):
            reservation = None
            conn = None
            start = time.monotonic()
            watchdog = None
            try:
                assert self.path == '/api/chat'
                size = int(self.headers['Content-Length'])
                assert 0 < size <= 65536
                raw = self.rfile.read(size)
                body = json.loads(raw)
                assert body['model'] == MODEL and body.get('stream') is False
                assert 0 < body['options']['num_predict'] <= 1024
                assert 0 < body['options']['num_ctx'] <= 8192
                assert owned.process.poll() is None
                reservation = gate.reserve(raw, package_sha(), scenario())
                row = {'reservation': reservation, 'request': body, 'request_sha256': hashlib.sha256(raw).hexdigest(), 'request_raw_utf8': raw.decode('utf-8'), 'status': 'reserved_unknown'}
                evidence.append(row)
                durable_jsonline(gate.path.parent / 'wire.jsonl', row)
                watchdog = threading.Timer(85, owned.stop)
                watchdog.daemon = True
                watchdog.start()
                conn = http.client.HTTPConnection('127.0.0.1', owned.port, timeout=85)
                conn.request('POST', '/api/chat', body=raw, headers={'Content-Type': 'application/json'})
                reply = conn.getresponse()
                response = reply.read(1048577)
                assert len(response) <= 1048576 and reply.status == 200
                parsed = json.loads(response)
                usage = {key: parsed.get(key) for key in ['prompt_eval_count', 'eval_count', 'total_duration', 'load_duration', 'prompt_eval_duration', 'eval_duration']}
                elapsed = time.monotonic() - start
                gate.finish(reservation, elapsed, response, usage)
                row.update(status='returned', elapsed=elapsed, response=parsed, response_sha256=hashlib.sha256(response).hexdigest(), response_raw_utf8=response.decode('utf-8'))
                durable_jsonline(gate.path.parent / 'wire.jsonl', row)
                self.send_response(200)
                self.send_header('Content-Type', 'application/json')
                self.send_header('Content-Length', str(len(response)))
                self.end_headers()
                self.wfile.write(response)
            except Exception as error:
                if reservation is not None:
                    # Unknown retains the entire90s slot and blocks future requests.
                    owned.stop()
                    assert owned.stopped
                    durable_jsonline(gate.path.parent / 'wire.jsonl', {'reservation': reservation, 'status': 'reserved_unknown', 'error': str(error), 'owned_server_stopped': True})
                data = json.dumps({'error': str(error), 'reservation': reservation}).encode()
                try:
                    self.send_response(502)
                    self.send_header('Content-Type', 'application/json')
                    self.send_header('Content-Length', str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
                except OSError:
                    pass
            finally:
                if watchdog:
                    watchdog.cancel()
                if conn:
                    conn.close()
    return Proxy


def local_proof(models):
    models = Path(models).resolve(strict=True)
    manifest = models / 'manifests/registry.ollama.ai/library/llama3.2/latest'
    raw = manifest.read_bytes()
    meta = json.loads(raw)
    layers = []
    for layer in meta['layers']:
        if layer['mediaType'] != 'application/vnd.ollama.image.model':
            continue
        blob = models / 'blobs' / layer['digest'].replace(':', '-')
        hasher = hashlib.sha256()
        with open(blob, 'rb') as stream:
            assert stream.read(4) == b'GGUF'
            stream.seek(0)
            for chunk in iter(lambda: stream.read(1048576), b''):
                hasher.update(chunk)
        assert hasher.hexdigest() == layer['digest'].split(':')[1]
        assert blob.stat().st_size == layer['size']
        layers.append({'path': str(blob), 'sha256': hasher.hexdigest(), 'bytes': blob.stat().st_size})
    assert layers
    binary = Path('/usr/local/bin/ollama')
    return {'model': MODEL, 'tag_digest': MODEL_DIGEST,
        'manifest_sha256': hashlib.sha256(raw).hexdigest(), 'local_weights': layers,
        'server_binary_sha256': hashlib.sha256(binary.read_bytes()).hexdigest(),
        'server_binary_version': subprocess.check_output([binary, '--version'], text=True).strip(),
        'transport': 'direct127.0.0.1socket/noHTTPredirects/noenvironmentproxy',
        'server_env': 'OLLAMA_NO_CLOUD=1;explicit existing OLLAMA_MODELS;no credentials'}


def selftest():
    # No local inference: exercise concurrency, durability, unknown and caps.
    with tempfile.TemporaryDirectory(prefix='wave3-guard-test-') as folder:
        gate = CampaignGate(Path(folder) / 'ledger.sqlite')
        ident = gate.reserve(b'request', 'a' * 40, 'selftest')
        try:
            CampaignGate(gate.path).reserve(b'blocked', 'a' * 40, 'selftest')
            raise AssertionError('Unknown was released')
        except ValueError:
            pass
        gate.finish(ident, 1.25, b'response', {'eval_count': 2})
        for _ in range(MAX_REQUESTS - 1):
            ident = gate.reserve(b'request', 'a' * 40, 'selftest')
            gate.finish(ident, .01, b'response', {})
        try:
            gate.reserve(b'overflow', 'a' * 40, 'selftest')
            raise AssertionError('Cap exceeded')
        except ValueError:
            pass
        assert len(gate.records()) == MAX_REQUESTS
        assert MAX_REQUESTS * SLOT_SECONDS == 3600
        concurrent = CampaignGate(Path(folder) / 'concurrent.sqlite')
        winners = []
        def race():
            try:
                winners.append(concurrent.reserve(b'race', 'b' * 40, 'selftest'))
            except ValueError:
                pass
        workers = [threading.Thread(target=race) for _ in range(8)]
        for worker in workers: worker.start()
        for worker in workers: worker.join()
        assert len(winners) == 1
        owned = OwnedOllama.__new__(OwnedOllama)
        owned.stop_lock = threading.Lock()
        owned.stopped = False
        owned.stop_error = None
        owned.log = open(Path(folder) / 'fake.log', 'wb')
        owned.process = subprocess.Popen(['python3', '-c', 'import subprocess,time; subprocess.Popen(["sleep","60"]); time.sleep(60)'], start_new_session=True)
        started = time.monotonic()
        timer = threading.Timer(.1, owned.stop)
        timer.start(); timer.join(5)
        owned.stop()
        assert owned.stopped and time.monotonic() - started < 5
    print('PASS campaign guard: durable unknown quarantine,40request/3600second reservations; no inference')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--self-test', action='store_true')
    args = parser.parse_args()
    if args.self_test:
        selftest()
    else:
        parser.error('Use --self-test; real runner is added after frozen criteria')
