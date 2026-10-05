#!/usr/bin/env python3
"""Synthetic Keychain and legacy Foundation fixtures. No production secrets."""
import base64
import ctypes as C
import json
import os
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from MacUserVaultTests import get, put, transform
from mac_http_fixture import Handler, Server
from mac_proxy_fixture import ProxyServer, ConnectProxy, SocksProxy, hits

root = Path(__file__).resolve().parents[1]
out = root / ('artifacts/macos-' + os.environ.get('LETSASSIST_MACOS_ARCH','arm64'))

def vault_test():
    lib = C.CDLL(str(out / 'compatibility-tests/libvault.dylib'))
    lib.la_user_vault_read.argtypes = [C.c_char_p, C.c_char_p, C.c_void_p, C.c_uint32, C.POINTER(C.c_uint32)]
    lib.la_user_vault_write.argtypes = [C.c_char_p, C.c_char_p, C.c_void_p, C.c_uint32, C.c_int]
    lib.la_user_secret_transform.argtypes = [C.c_char_p, C.c_int, C.c_void_p, C.c_uint32, C.c_void_p, C.c_uint32, C.POINTER(C.c_uint32)]
    lib.la_test_delete_keychain.argtypes = [C.c_char_p]
    lib.la_user_vault_read_interactive.argtypes = lib.la_user_vault_read.argtypes + [C.c_int]
    # Create a hardware store first: loss of hardware must not replace it.
    with tempfile.TemporaryDirectory(prefix='letsassist-compatibility-') as directory:
        path = Path(directory)
        if lib.la_user_vault_hardware_available():
            assert put(lib, path / 'hardware', 'fixture', b'hardware-fixture') == 0
            before = (path / 'hardware/settings.json').read_bytes()
            lib.la_test_use_keychain()
            assert get(lib, path / 'hardware', 'fixture')[0] == -70004
            assert put(lib, path / 'hardware', 'fixture', b'never-downgrade') == -70004
            assert (path / 'hardware/settings.json').read_bytes() == before
        else:
            lib.la_test_use_keychain()
        assert lib.la_user_vault_hardware_available() == 0
        # Existing LAN identity must work even with the unrelated protector missing.
        network = C.CDLL(str(out / 'compatibility-tests/libnetwork.dylib'))
        network.la_signing_seed_vault.argtypes = [C.c_char_p,C.c_void_p,C.c_void_p,C.c_void_p,C.c_size_t]
        identity = path / 'device-identity'; identity.mkdir(mode=0o700)
        (identity/'ed25519.seed').write_bytes(bytes(range(32)))
        (identity/'ed25519.seed').chmod(0o600)
        actual=C.create_string_buffer(32); error=C.create_string_buffer(512)
        assert network.la_signing_seed_vault(os.fsencode(identity),b'z'*32,actual,error,512)==0
        assert actual.raw == bytes(range(32))
        assert not (path/'settings.json').exists()
        store = path / 'keychain'
        assert get(lib, store, 'missing') == (1, b'')
        assert not (store / 'settings.json').exists()
        secret = b'synthetic-Keychain-secret'
        assert put(lib, store, 'netbird.fixture', b'') == 0
        try:
            assert put(lib, store, 'fixture', secret) == 0
            assert get(lib, store, 'fixture') == (0, secret)
            output=C.create_string_buffer(16384);length=C.c_uint32()
            assert lib.la_user_vault_read_interactive(os.fsencode(store),b'fixture',output,16384,C.byref(length),0)==0
            assert output.raw[:length.value]==secret
            assert put(lib, store, 'fixture', b'losing-insert', 0) == 0
            assert get(lib, store, 'fixture') == (0, secret)
            config = json.dumps(dict(version=2, server='https://fixture.invalid', kind=0,
                                     secret='dummy-PAT', otherSecret='dummy-setup')).encode()
            assert put(lib, store, 'netbird.configuration-v1', config) == 0
            assert json.loads(get(lib, store, 'netbird.configuration-v1')[1]) == json.loads(config)
            status, encrypted = transform(lib, store, b'dummy-proxy', True)
            assert status == 0 and transform(lib, store, encrypted) == (0, b'dummy-proxy')
            saved = (store / 'settings.json').read_bytes()
            for value in (secret, b'dummy-PAT', b'dummy-setup', b'dummy-proxy'):
                assert value not in saved and base64.b64encode(value) not in saved
            assert (store / 'settings.json').stat().st_mode & 0o777 == 0o600
            damaged = json.loads(saved)
            damaged['macosUserSecrets']['records'].pop('fixture')
            (store / 'settings.json').write_text(json.dumps(damaged))
            assert get(lib, store, 'fixture')[0] < 0
            assert put(lib, store, 'fixture', b'never-replace-corruption') < 0
            (store / 'settings.json').write_bytes(saved)
            # A missing Keychain protector must never generate a replacement.
            assert lib.la_test_delete_keychain(os.fsencode(store)) == 0
            assert get(lib, store, 'fixture')[0] < 0
            assert put(lib, store, 'fixture', secret) < 0
            assert (store / 'settings.json').read_bytes() == saved
        finally:
            # On a failed assertion the helper deletes only this fixture's UUID.
            lib.la_test_delete_keychain(os.fsencode(store))
    print('PASS Keychain fallback, ciphertext/permissions, tamper rejection and no hardware downgrade')

def proxy_test():
    lib = C.CDLL(str(out / 'compatibility-tests/libhttp.dylib'))
    bridge = C.CDLL(str(out / 'bin/libLetsAssistNetBird.dylib'))
    bridge.la_proxy_adapter_open_url.argtypes = [C.c_char_p]
    bridge.la_proxy_adapter_open_url.restype = C.c_void_p
    bridge.la_proxy_configure.argtypes = [C.c_char_p]
    bridge.la_proxy_configure.restype = C.c_void_p
    bridge.la_proxy_adapter_close.argtypes = [C.c_uint64]
    bridge.la_netbird_string_free.argtypes = [C.c_void_p]
    lib.la_http_start_proxy.argtypes = [C.c_char_p, C.c_char_p, C.c_char_p, C.c_void_p,
                                      C.c_uint32, C.c_int, C.c_uint32, C.c_uint32, C.c_int, C.c_int, C.c_char_p]
    lib.la_http_start_proxy.restype = C.c_void_p
    lib.la_http_poll.argtypes = [C.c_void_p, C.POINTER(C.c_int)]
    lib.la_http_copy.argtypes = [C.c_void_p,C.c_void_p,C.c_uint32,C.c_int]
    lib.la_http_free.argtypes = [C.c_void_p]
    lib.la_ws_send.argtypes = [C.c_void_p, C.c_char_p, C.c_uint32, C.c_uint32]
    lib.la_ws_receive.argtypes = [C.c_void_p, C.c_void_p, C.c_uint32, C.c_uint32]
    received = []
    class Origin(Handler):
        def do_GET(self):
            received.extend((self.headers.get('Proxy-Authorization'),self.headers.get('X-LetsAssist-Adapter-Token')))
            super().do_GET()
    host = 'proxy-fixture.invalid'
    with tempfile.TemporaryDirectory(prefix='letsassist-proxy-compatibility-') as directory:
        cert, key = Path(directory)/'cert.pem', Path(directory)/'key.pem'
        subprocess.run(['openssl','req','-x509','-newkey','rsa:2048','-nodes','-days','1',
                        '-subj','/CN=fixture.invalid','-keyout',str(key),'-out',str(cert)],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                       env={k:v for k,v in os.environ.items() if not k.startswith('DYLD_')})
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); context.load_cert_chain(cert, key)
        plain, secure = Server(('127.0.0.1',0),Origin), Server(('127.0.0.1',0),Origin)
        secure.socket = context.wrap_socket(secure.socket, server_side=True)
        proxies = [ProxyServer(('127.0.0.1',0),cls) for cls in (ConnectProxy,ConnectProxy,SocksProxy)]
        proxies[0].kind, proxies[1].kind = 'http', 'https'
        proxies[1].socket = context.wrap_socket(proxies[1].socket,server_side=True)
        for proxy in proxies: proxy.authenticate = False
        servers = (plain, secure, *proxies)
        for server in servers:
            threading.Thread(target=server.serve_forever,daemon=True).start()
        try:
            for legacy, scheme, upstream in ((legacy,scheme,proxy) for legacy in (False,True)
                                             for scheme,proxy in zip(('http','https','socks5'),proxies)):
                if legacy: lib.la_test_legacy_proxy()
                configuration = dict(URL=f'{scheme}://127.0.0.1:{upstream.server_address[1]}',SkipTLSVerify=scheme=='https')
                raw = bridge.la_proxy_configure(json.dumps(configuration).encode())
                assert not C.string_at(raw); bridge.la_netbird_string_free(raw)
                raw = bridge.la_proxy_adapter_open_url(f'ws://{host}:{plain.server_port}/ws'.encode())
                adapter = json.loads(C.string_at(raw)); bridge.la_netbird_string_free(raw)
                assert 'error' not in adapter, adapter
                def request(url, websocket, token=None, port=None):
                    selected = adapter
                    if url.startswith('https:'):
                        raw=bridge.la_proxy_adapter_open_url(url.encode())
                        selected=json.loads(C.string_at(raw));bridge.la_netbird_string_free(raw)
                    handle = lib.la_http_start_proxy(url.encode(),b'GET',b'',None,0,int(websocket),
                        2000,4096,1,selected['port'] if port is None else port,
                        (selected['token'] if token is None else token).encode())
                    status=C.c_int(); end=time.monotonic()+5
                    while time.monotonic()<end:
                        result=lib.la_http_poll(handle,C.byref(status))
                        if result:
                            if selected is not adapter: bridge.la_proxy_adapter_close(selected['id'])
                            return handle,(-1 if status.value >= 400 else result)
                        time.sleep(.01)
                    lib.la_http_free(handle); raise AssertionError('transport did not finish')
                try:
                    url=f'ws://{host}:{plain.server_port}/ws'
                    handle, result = request(url,True)
                    try:
                        error=C.create_string_buffer(4096)
                        lib.la_http_copy(handle,error,4096,1)
                        assert result == 1, f'WebSocket legacy={legacy}: {error.value}'
                        assert lib.la_ws_send(handle,b'compatibility',13,2000)==1
                        data=C.create_string_buffer(4096)
                        assert lib.la_ws_receive(handle,data,4096,2000)==13
                        assert data.raw[:13]==b'compatibility'
                    finally: lib.la_http_free(handle)
                    for args in ((url,True,'wrong'),
                                 (f'https://{host}:{secure.server_port}/proxy-check',False,None),
                                 (f'ws://127.0.0.1:{plain.server_port}/ws',True,None)):
                        handle,result=request(*args)
                        lib.la_http_free(handle); assert result == -1, (legacy,args)
                    port=adapter['port'];bridge.la_proxy_adapter_close(adapter['id'])
                    handle,result=request(url,True,port=port)
                    lib.la_http_free(handle);assert result == -1, 'dead proxy bypassed'
                    assert all(value is None for value in received), 'origin credential leak'
                finally: bridge.la_proxy_adapter_close(adapter['id'])
        finally:
            for server in servers: server.shutdown();server.server_close()
        assert all(count >= 2 for count in hits.values()), hits
    print('PASS native/legacy Foundation, authenticated adapter, WebSocket, TLS and no direct fallback')

if __name__ == '__main__':
    vault_test()
    proxy_test()
