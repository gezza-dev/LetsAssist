#!/usr/bin/env python3
"""Local Nostr relay fixture for the real Foundation/Pascal signed dial.
Does not contact public infrastructure or use the application's stored identity.
"""
import base64
import hashlib
import http.server
import json
import struct
import subprocess
import sys
import threading

lock = threading.RLock()
subscribers = set()

class Relay(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *args):
        pass
    def send(self, data):
        payload = json.dumps(data, separators=(',', ':')).encode()
        prefix = b'\x81'
        if len(payload) < 126:
            prefix += bytes([len(payload)])
        else:
            prefix += b'\x7e' + struct.pack('!H', len(payload))
        with self.output_lock:
            self.wfile.write(prefix + payload)
            self.wfile.flush()
    def read_exact(self, size):
        result = self.rfile.read(size)
        if len(result) != size:
            raise EOFError()
        return result
    def do_GET(self):
        key = self.headers.get('Sec-WebSocket-Key')
        if not key:
            self.send_error(400)
            return
        self.output_lock = threading.Lock()
        self.subscription = None
        self.topic = None
        accept = base64.b64encode(hashlib.sha1((key+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode()
        self.send_response(101)
        self.send_header('Upgrade', 'websocket')
        self.send_header('Connection', 'Upgrade')
        self.send_header('Sec-WebSocket-Accept', accept)
        self.end_headers()
        self.connection.settimeout(20)
        with lock:
            subscribers.add(self)
        try:
            while True:
                first, second = self.read_exact(2)
                length = second & 127
                if length == 126:
                    length = struct.unpack('!H', self.read_exact(2))[0]
                elif length == 127:
                    length = struct.unpack('!Q', self.read_exact(8))[0]
                if length > 16384 or not second & 128:
                    raise ValueError('invalid client frame')
                mask = self.read_exact(4)
                raw = self.read_exact(length)
                raw = bytes(b ^ mask[i % 4] for i, b in enumerate(raw))
                opcode = first & 15
                if opcode == 8:
                    with self.output_lock:
                        self.wfile.write(b'\x88'+bytes([len(raw)])+raw)
                        self.wfile.flush()
                    break
                if opcode != 1:
                    continue
                message = json.loads(raw)
                with lock:
                    if message[0] == 'REQ':
                        self.subscription = message[1]
                        self.topic = message[2]['#t'][0]
                        self.send(['EOSE', self.subscription])
                    elif message[0] == 'EVENT':
                        event = message[1]
                        self.send(['OK', event['id'], True, ''])
                        topics = [t[1] for t in event['tags'] if len(t)>1 and t[0]=='t']
                        for peer in list(subscribers):
                            if peer.subscription and peer.topic in topics:
                                try:
                                    # Duplicated relay delivery must be de-duplicated.
                                    peer.send(['EVENT', peer.subscription, event])
                                    peer.send(['EVENT', peer.subscription, event])
                                except OSError:
                                    subscribers.discard(peer)
                    elif message[0] == 'CLOSE':
                        self.subscription = None
        except (OSError, EOFError, ValueError, KeyError):
            pass
        finally:
            with lock:
                subscribers.discard(self)
            self.close_connection = True

class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    def handle_error(self, *args):
        pass

server = Server(('127.0.0.1', 0), Relay)
threading.Thread(target=server.serve_forever, daemon=True).start()
try:
    result = subprocess.run(sys.argv[1:] + [f'ws://127.0.0.1:{server.server_port}'], timeout=45)
finally:
    server.shutdown()
    server.server_close()
sys.exit(result.returncode)
