#!/usr/bin/env python3
"""Loopback-only native proxy tests. All credentials are fixed dummy fixtures."""
import base64
import pathlib
import select
import socket
import socketserver
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
from mac_http_fixture import Handler, Server

hits = {'http': 0, 'https': 0, 'socks': 0}
leaks = []
class Origin(Handler):
    def do_GET(self):
        if self.headers.get('Proxy-Authorization'):
            leaks.append('origin received proxy credentials')
        if self.path == '/proxy-check':
            self.respond(200, b'proxy-ok')
        else:
            super().do_GET()

def tunnel(client, upstream):
    try:
        while True:
            ready, _, _ = select.select([client, upstream], [], [], 5)
            if not ready:
                return
            for src in ready:
                data = src.recv(65536)
                if not data:
                    return
                (upstream if src is client else client).sendall(data)
    except OSError:
        pass
    finally:
        upstream.close()

class ConnectProxy(socketserver.StreamRequestHandler):
    def handle(self):
        try:
            line = self.rfile.readline().decode().split()
            if len(line) != 3:
                return
            headers = {}
            while True:
                raw = self.rfile.readline().strip()
                if not raw:
                    break
                k, v = raw.decode().split(':', 1)
                headers[k.lower()] = v.strip()
            expected = 'Basic ' + base64.b64encode(b'fixture-user:fixture-password').decode()
            if getattr(self.server, 'authenticate', True) and headers.get('proxy-authorization') != expected:
                self.wfile.write(b'HTTP/1.1 407 Proxy Authentication Required\r\nContent-Length: 0\r\n\r\n')
                return
            assert line[0] == 'CONNECT'
            host, port = line[1].rsplit(':', 1)
            assert host in ('127.0.0.1', 'localhost', 'proxy-fixture.invalid'), 'fixture must not reach external hosts'
            upstream = socket.create_connection(('127.0.0.1', int(port)), timeout=3)
            hits[self.server.kind] += 1
            self.wfile.write(b'HTTP/1.1 200 Connection Established\r\n\r\n')
            tunnel(self.connection, upstream)
        except (OSError, ValueError):
            pass

class SocksProxy(socketserver.StreamRequestHandler):
    def handle(self):
        try:
            assert self.rfile.read(1) == b'\x05'
            self.rfile.read(self.rfile.read(1)[0])
            if getattr(self.server, 'authenticate', True):
                self.wfile.write(b'\x05\x02')
                assert self.rfile.read(1) == b'\x01'
                user = self.rfile.read(self.rfile.read(1)[0])
                password = self.rfile.read(self.rfile.read(1)[0])
                if (user, password) != (b'fixture-user', b'fixture-password'):
                    self.wfile.write(b'\x01\x01')
                    return
                self.wfile.write(b'\x01\x00')
            else:
                self.wfile.write(b'\x05\x00')
            version, cmd, _, atyp = self.rfile.read(4)
            assert (version, cmd) == (5, 1)
            if atyp == 1:
                host = socket.inet_ntoa(self.rfile.read(4))
            elif atyp == 3:
                host = self.rfile.read(self.rfile.read(1)[0]).decode()
            else:
                raise ValueError('unexpected address')
            assert host in ('127.0.0.1', 'localhost', 'proxy-fixture.invalid')
            port = struct.unpack('!H', self.rfile.read(2))[0]
            upstream = socket.create_connection(('127.0.0.1', port), timeout=3)
            hits['socks'] += 1
            self.wfile.write(b'\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x00')
            tunnel(self.connection, upstream)
        except (OSError, ValueError, IndexError):
            pass

class ProxyServer(socketserver.ThreadingTCPServer):
    daemon_threads = True
    def handle_error(self, request, client_address):
        pass

def main():
    with tempfile.TemporaryDirectory(prefix='letsassist-proxy-') as temp:
        temp = pathlib.Path(temp)
        cert, key = temp/'cert.pem', temp/'key.pem'
        subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
            '-subj', '/CN=localhost', '-keyout', str(key), '-out', str(cert)],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        plain, secure = Server(('127.0.0.1', 0), Origin), Server(('127.0.0.1', 0), Origin)
        secure.socket = context.wrap_socket(secure.socket, server_side=True)
        http, https, socks = [ProxyServer(('127.0.0.1', 0), c) for c in (ConnectProxy, ConnectProxy, SocksProxy)]
        http.kind, https.kind = 'http', 'https'
        https.socket = context.wrap_socket(https.socket, server_side=True)
        dead = socket.socket();dead.bind(('127.0.0.1', 0))
        servers = (plain, secure, http, https, socks)
        for server in servers:
            threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            result = subprocess.run([sys.argv[1], sys.argv[2], str(temp),
                f'http://127.0.0.1:{plain.server_port}', f'https://127.0.0.1:{secure.server_port}',
                str(http.server_address[1]), str(https.server_address[1]), str(socks.server_address[1]),
                str(dead.getsockname()[1])], timeout=60)
            assert result.returncode == 0, f'native proxy test failed; observed routes={hits}'
            assert all(v >= 2 for v in hits.values()), f'proxy not used: {hits}'
            assert not leaks, leaks
            print('PASS fixture observed all proxy routes and no origin credential leak')
        finally:
            dead.close()
            for server in servers:
                server.shutdown();server.server_close()

if __name__ == '__main__':
    main()
