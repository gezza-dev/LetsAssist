"""No desktop access: missing-bus refusal and cancellation during setup."""
import ctypes as C
import os
from pathlib import Path
import sys
import time

os.environ['DBUS_SESSION_BUS_ADDRESS'] = 'unix:path=/nonexistent-letsassist-fixture-bus'
lib = C.CDLL(str(Path(sys.argv[1]).resolve()))
lib.la_wayland_open.argtypes = [C.c_char_p, C.c_uint32]
lib.la_wayland_open.restype = C.c_void_p
lib.la_wayland_close.argtypes = [C.c_void_p]
lib.la_wayland_state.argtypes = [C.c_void_p, C.c_void_p, C.c_uint32]
assert not lib.la_wayland_open(b'', 0)
assert not lib.la_wayland_open(b'', 61)
for immediate in [False, True]:
    for _ in range(10):
        handle = lib.la_wayland_open(b'', 30)
        assert handle
        if not immediate:
            deadline = time.monotonic() + 2
            error = C.create_string_buffer(256)
            while time.monotonic() < deadline:
                state = lib.la_wayland_state(handle, error, len(error))
                if state < 0:
                    break
                time.sleep(.01)
            assert state == -1 and error.value
        started = time.monotonic()
        lib.la_wayland_close(handle)
        assert time.monotonic() - started < 2
print('PASS: unavailable desktop bus fails closed; 20 setup/cancel/cleanup cycles; no capture requested')
