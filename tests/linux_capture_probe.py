"""Explicit live portal test. Never saves/prints pixels or injects input."""
import ctypes as C
from pathlib import Path
import sys
import time

lib = C.CDLL(str(Path(sys.argv[1]).resolve()))
lib.la_wayland_open.argtypes = [C.c_char_p, C.c_uint32]
lib.la_wayland_open.restype = C.c_void_p
lib.la_wayland_state.argtypes = [C.c_void_p, C.c_void_p, C.c_uint32]
lib.la_wayland_frame.argtypes = [C.c_void_p, C.c_void_p, C.c_uint64, C.c_void_p, C.c_void_p, C.c_void_p]
lib.la_wayland_frame.restype = C.c_int64
lib.la_wayland_close.argtypes = [C.c_void_p]
lib.la_wayland_input_capabilities.argtypes = [C.c_void_p]
lib.la_wayland_input_backend.argtypes = [C.c_void_p]
lib.la_wayland_control_enabled.argtypes = [C.c_void_p]
if len(sys.argv) < 3 or sys.argv[2] != '--live':
    raise SystemExit('Pass --live to request OS screen sharing permission')
metadata = '--metadata' in sys.argv
if metadata:
    lib.la_wayland_open_monitor.argtypes = [C.c_char_p,C.c_uint32,C.c_uint32,C.c_int32,C.c_int32,C.c_uint32,C.c_uint32]
    lib.la_wayland_open_monitor.restype = C.c_void_p
    lib.la_wayland_cursor_status.argtypes = [C.c_void_p]
    lib.la_wayland_cursor.argtypes = [C.c_void_p,C.c_void_p,C.c_void_p,C.c_uint32]
    # Explicit target geometry; never infer a different screen if absent.
    geometry = list(map(int,sys.argv[sys.argv.index('--metadata')+1:]))
    if len(geometry) != 4:
        raise SystemExit('Pass --metadata left top logical-width logical-height')
    handle = lib.la_wayland_open_monitor(b'',30,2,*geometry)
else:
    handle = lib.la_wayland_open(b'', 30)
if not handle:
    raise SystemExit('Cannot allocate capture session')
error = C.create_string_buffer(256)
print('DESKTOP_PORTAL_WAITING: select a monitor in the OS chooser; no input is sent', flush=True)
frames = 0
try:
    deadline = time.monotonic() + 125
    width = C.c_uint32(); height = C.c_uint32(); timestamp = C.c_uint64()
    storage = None
    previous_detail = None
    while time.monotonic() < deadline:
        state = lib.la_wayland_state(handle, error, len(error))
        detail = error.value.decode()
        if detail != previous_detail:
            print(f'Portal state={state}: {detail}', flush=True)
            previous_detail = detail
        if state < 0:
            raise RuntimeError(error.value.decode() or 'Desktop session was closed')
        size = lib.la_wayland_frame(handle, None, 0, C.byref(width), C.byref(height), C.byref(timestamp))
        if size > 0:
            if size != width.value * height.value * 4 or size > 128 * 1024 * 1024:
                raise RuntimeError('Invalid capture geometry')
            if storage is None or len(storage) != size:
                storage = C.create_string_buffer(size)
            copied = lib.la_wayland_frame(handle, storage, len(storage), C.byref(width), C.byref(height), C.byref(timestamp))
            if copied == size:
                frames += 1
            if frames >= 3:
                if not metadata:
                    break
                values = (C.c_uint32*11)()
                pixels = C.create_string_buffer(96*96*4)
                if lib.la_wayland_cursor(handle,values,pixels,len(pixels)) == 1:
                    print(f'PASS LIVE selected monitor + cursor metadata: status={lib.la_wayland_cursor_status(handle)}, visible={values[0]}, image={values[7]}x{values[8]}',flush=True)
                    break
        time.sleep(.02)
    if metadata and not (lib.la_wayland_cursor_status(handle) & 4):
        raise RuntimeError(f'Cursor metadata not received, status={lib.la_wayland_cursor_status(handle)}')
    if frames < 3:
        raise RuntimeError('Portal capture did not produce three frames')
    deadline = time.monotonic() + 2
    while time.monotonic() < deadline and lib.la_wayland_input_capabilities(handle) != 31:
        time.sleep(.02)
    assert not lib.la_wayland_control_enabled(handle)
    print(f'Input capability probe only: mask={lib.la_wayland_input_capabilities(handle)}, backend={lib.la_wayland_input_backend(handle)} (1=EIS, 2=portal); control disabled', flush=True)
    print(f'PASS portal + PipeWire: frames={frames}, {width.value}x{height.value}, input disabled', flush=True)
finally:
    if 'storage' in locals() and storage is not None:
        C.memset(storage, 0, len(storage))
    started = time.monotonic()
    lib.la_wayland_close(handle)
    print(f'Capture cleanup: {time.monotonic()-started:.3f}s', flush=True)
