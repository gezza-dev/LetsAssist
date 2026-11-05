"""Disposable identity files and loopback UDP; never uses installation keys."""
import concurrent.futures
import ctypes as C
from pathlib import Path
import socket
import sys
import tempfile
import unittest

LIB = C.CDLL(str(Path(sys.argv.pop(1)).resolve()))
LIB.la_signing_seed_vault.argtypes = [C.c_char_p, C.c_void_p, C.c_void_p, C.c_void_p, C.c_size_t]
LIB.la_lan_send.argtypes = [C.c_int, C.c_uint32, C.c_uint16, C.c_void_p, C.c_int]
LIB.la_lan_receive.argtypes = [C.c_int, C.c_void_p, C.c_void_p, C.c_void_p, C.c_int]


def load(directory, value=17):
    candidate = (C.c_ubyte * 32)(*[value] * 32)
    output = (C.c_ubyte * 32)(*[255] * 32)
    error = C.create_string_buffer(256)
    status = LIB.la_signing_seed_vault(bytes(directory), candidate, output, error, len(error))
    return status, bytes(output)


class LinuxNetworkTests(unittest.TestCase):
    def test_atomic_identity_and_permissions(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp) / 'identity'
            with concurrent.futures.ThreadPoolExecutor(8) as pool:
                results = list(pool.map(lambda v: load(directory, v), range(1, 33)))
            self.assertTrue(all(status == 0 for status, _ in results))
            self.assertEqual(len({seed for _, seed in results}), 1)
            self.assertEqual(load(directory, 99), results[0])
            self.assertEqual(directory.stat().st_mode & 0o777, 0o700)
            self.assertEqual((directory / 'ed25519.seed').stat().st_mode & 0o777, 0o600)
            self.assertEqual(list(directory.iterdir()), [directory / 'ed25519.seed'])

    def test_rejects_unsafe_identity_without_overwrite(self):
        for kind in ['directory_mode', 'file_mode', 'symlink', 'hardlink', 'truncated', 'fifo']:
            with self.subTest(kind=kind), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp); directory = root / 'identity'
                self.assertEqual(load(directory)[0], 0)
                key = directory / 'ed25519.seed'
                if kind == 'directory_mode': directory.chmod(0o755)
                elif kind == 'file_mode': key.chmod(0o644)
                elif kind == 'hardlink': (root / 'alias').hardlink_to(key)
                elif kind == 'truncated': key.write_bytes(b'bad')
                else:
                    key.unlink()
                    if kind == 'symlink': key.symlink_to(root / 'outside')
                    else:
                        import os
                        os.mkfifo(key, 0o600)
                status, output = load(directory, 99)
                self.assertNotEqual(status, 0)
                self.assertEqual(output, bytes(32))
                self.assertFalse((root / 'outside').exists())

    def test_rejects_directory_symlink(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp); real = root / 'real'; real.mkdir(mode=0o700)
            alias = root / 'alias'; alias.symlink_to(real)
            self.assertNotEqual(load(alias)[0], 0)
            self.assertEqual(list(real.iterdir()), [])

    def test_loopback_udp(self):
        fd = LIB.la_lan_open(0)
        self.assertGreaterEqual(fd, 0)
        try:
            with socket.fromfd(fd, socket.AF_INET, socket.SOCK_DGRAM) as duplicate:
                port = duplicate.getsockname()[1]
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as peer:
                peer.bind(('127.0.0.1', 0)); peer.settimeout(2)
                address = int.from_bytes(socket.inet_aton('127.0.0.1'), sys.byteorder)
                self.assertEqual(LIB.la_lan_send(fd, address, peer.getsockname()[1], b'fixture', 7), 7)
                self.assertEqual(peer.recv(64), b'fixture')
                peer.sendto(b'reply', ('127.0.0.1', port))
                import select
                self.assertTrue(select.select([fd], [], [], 2)[0])
                source = C.c_uint32(); source_port = C.c_uint16(); data = C.create_string_buffer(64)
                self.assertEqual(LIB.la_lan_receive(fd, C.byref(source), C.byref(source_port), data, 64), 5)
                self.assertEqual(data.raw[:5], b'reply')
                self.assertEqual(source.value, address)
                self.assertEqual(source_port.value, peer.getsockname()[1])
        finally:
            LIB.la_lan_close(fd)


if __name__ == '__main__':
    unittest.main()
