#!/usr/bin/env python3
"""One PAC invocation in an isolated JS context; parent enforces wall timeout.
No JavaScript filesystem, shell, process or application credential APIs exist.
"""
import ctypes as C
import json
import resource
import socket
import sys
from pathlib import Path

resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
resource.setrlimit(resource.RLIMIT_CPU, (2, 2))
resource.setrlimit(resource.RLIMIT_AS, (256*1024*1024, 256*1024*1024))
resource.setrlimit(resource.RLIMIT_FSIZE, (0, 0))
resource.setrlimit(resource.RLIMIT_NOFILE, (32, 32))

def main():
    request = json.loads(sys.stdin.buffer.read(1100000))
    script, target, host = request['script'], request['target'], request['host']
    if not all(isinstance(x, str) for x in (script, target, host)):
        raise ValueError('Invalid PAC request')
    lib = C.CDLL('libduktape.so.207')
    def api(name, result, *args):
        fn = getattr(lib, name); fn.restype = result; fn.argtypes = args; return fn
    ptr, integer = C.c_void_p, C.c_int
    create = api('duk_create_heap', ptr, ptr, ptr, ptr, ptr, ptr)
    destroy = api('duk_destroy_heap', None, ptr)
    get = api('duk_get_global_string', integer, ptr, C.c_char_p)
    put = api('duk_put_global_string', integer, ptr, C.c_char_p)
    push = api('duk_push_lstring', C.c_char_p, ptr, C.c_char_p, C.c_size_t)
    string = api('duk_get_string', C.c_char_p, ptr, integer)
    null = api('duk_push_null', None, ptr)
    pop = api('duk_pop', None, ptr)
    call = api('duk_pcall', integer, ptr, integer)
    callback_type = C.CFUNCTYPE(integer, ptr)
    function = api('duk_push_c_function', integer, ptr, callback_type, integer)
    @callback_type
    def dns(ctx):
        try:
            name = string(ctx, 0)
            address = socket.gethostbyname(name.decode('utf-8')) if name else None
            if address:
                data = address.encode('ascii'); push(ctx, data, len(data)); return 1
        except (OSError, UnicodeError):
            pass
        null(ctx); return 1
    @callback_type
    def my_ip(ctx):
        try:
            data = socket.gethostbyname(socket.gethostname()).encode('ascii')
        except OSError:
            data = b'127.0.0.1'
        push(ctx, data, len(data)); return 1
    @callback_type
    def alert(ctx):
        return 0
    ctx = create(None, None, None, None, None)
    if not ctx: raise RuntimeError('PAC context unavailable')
    try:
        for name, callback, argc in [(b'dnsResolve', dns, 1), (b'myIpAddress', my_ip, 0), (b'alert', alert, 1)]:
            function(ctx, callback, argc); put(ctx, name)
        helper = Path(__file__).resolve().parent/'pacutils.js'
        if not helper.exists():
            helper = Path(__file__).resolve().parents[2]/'native/linux/pac/pacutils.js'
        for source in [helper.read_text(), script]:
            get(ctx, b'eval'); data = source.encode('utf-8'); push(ctx, data, len(data))
            if call(ctx, 1): raise ValueError('PAC script evaluation failed')
            pop(ctx)
        get(ctx, b'FindProxyForURL')
        for value in (target, host):
            data = value.encode('utf-8'); push(ctx, data, len(data))
        if call(ctx, 2): raise ValueError('PAC routing failed')
        result = string(ctx, -1)
        if result is None or len(result)>4096: raise ValueError('Invalid PAC route')
        print(json.dumps({'route':result.decode('utf-8')}))
    finally:
        destroy(ctx)

if __name__ == '__main__':
    try: main()
    except Exception:
        # Never echo PAC source, destination URLs or interpreter exception data.
        print('PAC evaluation failed', file=sys.stderr); sys.exit(1)
