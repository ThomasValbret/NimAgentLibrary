"""Offline socket/TLS oracles for the optional Linux web tool."""
import json
import os
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

qa = Path(sys.argv[1]).resolve()
assert socket.if_nameindex() == [(1, 'lo')]
os.chdir(qa)
def run(*argv):
    subprocess.run(argv, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

run('ip', 'link', 'set', 'lo', 'up')
ipv4, ipv6 = '93.184.216.34', '2606:4700::1234'
run('ip', 'addr', 'add', ipv4 + '/32', 'dev', 'lo')
run('ip', '-6', 'addr', 'add', ipv6 + '/128', 'dev', 'lo', 'nodad')
Path('hosts').write_text(f'{ipv4} fixture.example wrong.example\n127.0.0.1 private.example\n')
run('mount', '--bind', str(qa / 'hosts'), '/etc/hosts')
run('openssl', 'req', '-new', '-newkey', 'rsa:2048', '-nodes', '-x509', '-days', '1',
    '-subj', '/CN=Fixture root', '-keyout', 'root.key', '-out', 'root.pem')
run('openssl', 'req', '-new', '-newkey', 'rsa:2048', '-nodes', '-subj', '/CN=fixture.example',
    '-keyout', 'site.key', '-out', 'site.csr')
Path('extensions').write_text('subjectAltName=DNS:fixture.example\nextendedKeyUsage=serverAuth\n')
run('openssl', 'x509', '-req', '-in', 'site.csr', '-CA', 'root.pem', '-CAkey', 'root.key',
    '-CAcreateserial', '-days', '1', '-extfile', 'extensions', '-out', 'site.pem')
sni, seen = [], []
closed = threading.Event()
class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        seen.append((self.server.server_address[0], self.path, self.headers['Host']))
        if self.path == '/redirect':
            self.send_response(302)
            self.send_header('Location', 'http://127.0.0.1/never')
            self.end_headers()
            return
        self.send_response(200)
        self.end_headers()
        if self.path in ('/slow', '/cancel', '/large'):
            self.wfile.write(b'x' * (33 if self.path == '/large' else 1))
            self.wfile.flush()
            self.connection.settimeout(2)
            if self.connection.recv(1) == b'':
                closed.set()
        else:
            self.wfile.write(b'local witness')
    def log_message(self, *args): pass

class IPv6Server(ThreadingHTTPServer):
    address_family = socket.AF_INET6

servers = []
for addr, port in [(ipv4, 80), (ipv6, 80), ('127.0.0.1', 80), (ipv4, 443)]:
    server = (IPv6Server if ':' in addr else ThreadingHTTPServer)((addr, port), Handler)
    if port == 443:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain('site.pem', 'site.key')
        context.set_servername_callback(lambda sock, name, ctx: sni.append(name))
        server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    servers.append(server)

def probe(url, mode='system', code=None, ca='root.pem'):
    proc = subprocess.run([str(qa / 'probe'), url, ca, mode], capture_output=True, text=True,
                          check=True, timeout=5)
    result = json.loads(proc.stdout)
    assert result['lookups'] == int(mode == 'override'), result
    if code:
        error = json.loads(result['output'])['error']
        assert error['code'] == code and 'secret' not in result['output'], result
        return error
    assert result['output'] == 'local witness', result

try:
    probe('http://fixture.example/plain')
    probe('https://fixture.example/tls', 'override')
    assert sni == ['fixture.example']
    assert seen[-1] == (ipv4, '/tls', 'fixture.example')
    probe('https://wrong.example/?secret', code='tls_verification_failed')
    probe('https://fixture.example/untrusted', code='tls_verification_failed', ca='')
    assert seen[-1][1] == '/tls'
    probe(f'http://[{ipv6}]/six')
    assert seen[-1][0] == ipv6
    assert probe('http://fixture.example/redirect', code='http_status')['httpStatus'] == 302
    probe('http://private.example/never', code='blocked_destination')
    for path, mode, code in [('large','system','body_limit'), ('slow','system','timeout'),
                             ('cancel','cancel','cancelled')]:
        closed.clear()
        probe('http://fixture.example/' + path, mode, code)
        assert closed.wait(2) and seen[-1][1] == '/' + path, (path, seen)
    assert [item[1] for item in seen] == ['/plain','/tls','/six','/redirect','/large','/slow','/cancel'], seen
    print('PASS isolated HTTP IPv4/IPv6, HTTPS SNI/CA/name, single resolution, socket policy, redirect, streaming cap, timeout, cancellation and peer closure')
finally:
    for server in servers:
        server.shutdown()
        server.server_close()
