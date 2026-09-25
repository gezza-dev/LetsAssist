#!/usr/bin/env python3
"""Loopback fixtures; only dummy data, no application identity or credentials."""
import base64
import hashlib
import http.server
import pathlib
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *args):
        pass
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if self.headers.get('X-Probe') != 'yes':
            self.respond(400, b'missing header')
        else:
            self.respond(200, body)
    def respond(self, status, body, headers=()):
        self.send_response(status)
        self.send_header('Content-Length', str(len(body)))
        for key, value in headers:
            self.send_header(key, value)
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass
    def frame(self, opcode, data, final=True):
        first = opcode | (0x80 if final else 0)
        if len(data) < 126:
            header = bytes([first, len(data)])
        else:
            header = bytes([first, 126]) + struct.pack('!H', len(data))
        self.wfile.write(header + data)
        self.wfile.flush()
    def do_GET(self):
        if self.path == '/slow':
            time.sleep(2)
            return self.respond(200, b'late')
        if self.path == '/denied':
            return self.respond(403, b'denied')
        if self.path == '/redirect':
            return self.respond(302, b'', [('Location', '/must-not-follow')])
        if self.path == '/must-not-follow':
            return self.respond(500, b'redirect followed')
        if self.path == '/large':
            return self.respond(200, b'x'*5000)
        if self.path == '/large-stream':
            self.send_response(200)
            self.send_header('Transfer-Encoding', 'chunked')
            self.end_headers()
            self.wfile.write(b'1388\r\n'+b'x'*5000+b'\r\n0\r\n\r\n')
            return
        if self.path not in ('/ws', '/binary', '/oversize'):
            return self.respond(200, b'ok')
        key = self.headers['Sec-WebSocket-Key']
        accept = base64.b64encode(hashlib.sha1((key+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode()
        self.send_response(101)
        self.send_header('Upgrade', 'websocket')
        self.send_header('Connection', 'Upgrade')
        self.send_header('Sec-WebSocket-Accept', accept)
        self.end_headers()
        if self.path == '/binary':
            self.frame(2, b'binary')
        elif self.path == '/oversize':
            self.frame(1, b'x'*5000)
        self.connection.settimeout(5)
        try:
            while True:
                pair = self.rfile.read(2)
                if len(pair) != 2:
                    break
                opcode, length = pair[0] & 15, pair[1] & 127
                if length == 126:
                    length = struct.unpack('!H', self.rfile.read(2))[0]
                elif length == 127:
                    length = struct.unpack('!Q', self.rfile.read(8))[0]
                if length > 16384:
                    break
                mask = self.rfile.read(4) if pair[1] & 128 else b''
                data = self.rfile.read(length)
                if mask:
                    data = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
                if opcode == 8:
                    self.frame(8, data)
                    break
                if opcode == 1:
                    # Split inside the two-byte UTF8 character, interleave ping.
                    cut = max(1, len(data)-1)
                    self.frame(1, data[:cut], False)
                    self.frame(9, b'ping')
                    self.frame(0, data[cut:])
        except (OSError, ValueError):
            pass
        self.close_connection = True

class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    def handle_error(self, request, client_address):
        pass  # Expected resets from abort/oversize tests.

if __name__ == '__main__':
    with tempfile.TemporaryDirectory(prefix='letsassist-http-') as temp:
        cert = pathlib.Path(temp)/'cert.pem'
        key = pathlib.Path(temp)/'key.pem'
        subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
                        '-subj', '/CN=localhost', '-keyout', str(key), '-out', str(cert)],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        plain = Server(('127.0.0.1', 0), Handler)
        secure = Server(('127.0.0.1', 0), Handler)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        secure.socket = context.wrap_socket(secure.socket, server_side=True)
        for server in (plain, secure):
            threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            result = subprocess.run([sys.argv[1], sys.argv[2],
                f'http://127.0.0.1:{plain.server_port}', f'https://127.0.0.1:{secure.server_port}'], timeout=30)
        finally:
            for server in (plain, secure):
                server.shutdown()
                server.server_close()
        sys.exit(result.returncode)
