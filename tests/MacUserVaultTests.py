#!/usr/bin/env python3
"""Hardware-backed fixtures only: never reads production files or Keychain items."""
import base64
import ctypes
import json
import multiprocessing
import os
from pathlib import Path
import subprocess
import tempfile

LIBRARY = Path(__file__).resolve().parents[1] / 'artifacts/macos-arm64/vault-runtime/libletsassist_user_vault.dylib'

def api():
    lib = ctypes.CDLL(str(LIBRARY))
    lib.la_user_vault_read.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32)]
    lib.la_user_vault_write.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int]
    lib.la_user_secret_transform.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32, ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32)]
    return lib

def get(lib, root, name):
    output = ctypes.create_string_buffer(16384)
    length = ctypes.c_uint32()
    status = lib.la_user_vault_read(os.fsencode(root), name.encode(), output, len(output), ctypes.byref(length))
    if status != 0:
        assert length.value == 0
        assert output.raw == bytes(16384)
    return status, output.raw[:length.value]

def put(lib, root, name, value, replace=1):
    return lib.la_user_vault_write(os.fsencode(root), name.encode(), value, len(value), replace)

def concurrent(root, index):
    lib = api()
    assert put(lib, root, f'parallel-{index}', f'fixture-{index}'.encode()) == 0

def transform(lib, root, value, encrypt=False):
    output = ctypes.create_string_buffer(16384)
    actual = ctypes.c_uint32()
    status = lib.la_user_secret_transform(os.fsencode(root), int(encrypt), value, len(value), output, len(output), ctypes.byref(actual))
    if status != 0:
        assert actual.value == 0 and output.raw == bytes(16384)
    return status, output.raw[:actual.value]

def main():
    lib = api()
    with tempfile.TemporaryDirectory(prefix='letsassist-settings-se-') as parent:
        root = Path(parent) / 'settings'
        assert get(lib, root, 'missing') == (1, b'')
        secret = b'only-synthetic-fixture-secret'
        path = root / 'settings.json'
        path.write_text(json.dumps({'schemaVersion': 1, 'theme': {'mode': 'dark'}, 'recentTargets': ['fixture-peer']}))
        path.chmod(0o644) # pre-migration settings permissions
        assert put(lib, root, 'identity', secret) == 0
        assert get(lib, root, 'identity') == (0, secret)
        assert put(lib, root, 'identity', b'losing-insert', 0) == 0
        assert get(lib, root, 'identity') == (0, secret)
        assert path.stat().st_mode & 0o777 == 0o600
        assert root.stat().st_mode & 0o777 == 0o700
        initial = path.read_bytes()
        assert secret not in initial and base64.b64encode(secret) not in initial
        obj = json.loads(initial)
        assert obj['theme'] == {'mode': 'dark'} and obj['recentTargets'] == ['fixture-peer']
        assert 'master' not in obj['macosUserSecrets']
        config = {'version': 2, 'server': 'https://fixture.invalid', 'kind': 0, 'secret': 'synthetic-PAT', 'otherSecret': 'synthetic-setup-key'}
        assert put(lib, root, 'netbird.configuration-v1', json.dumps(config).encode()) == 0
        assert json.loads(get(lib,root,'netbird.configuration-v1')[1]) == config
        obj=json.loads(path.read_bytes())['macosUserSecrets']
        assert all(n in obj['records'] for n in ['netbird.configuration-v1.secret','netbird.configuration-v1.otherSecret'])
        for v in [b'synthetic-PAT',b'synthetic-setup-key']:
            assert v not in path.read_bytes() and base64.b64encode(v) not in path.read_bytes()
        status, encrypted = transform(lib,root,b'synthetic-proxy-password',True)
        assert status == 0 and encrypted.startswith(b'mac-se-v2:')
        assert transform(lib,root,encrypted) == (0,b'synthetic-proxy-password')
        assert b'synthetic-proxy-password' not in encrypted
        damaged=bytearray(encrypted); damaged[-10]^=1
        assert transform(lib,root,bytes(damaged))[0]<0
        assert put(lib, root, 'network', b'') == 0
        assert get(lib, root, 'network') == (0, b'')
        assert put(lib, root, 'network', b'must-not-resurrect', 0) == 0
        assert get(lib, root, 'network') == (0, b'')
        assert put(lib, root, '../invalid', b'bad') < 0
        assert put(lib, root, 'too-large', b'x' * 16385) < 0
        saved = path.read_bytes()
        for field in ['enclave', 'integrity.peer', 'integrity.salt', 'integrity.sealed', 'records.identity.sealed']:
            obj = json.loads(saved); target = obj['macosUserSecrets']
            *parts,key=field.split('.')
            for part in parts: target=target[part]
            raw=bytearray(base64.b64decode(target[key]));raw[len(raw)//2]^=1
            target[key]=base64.b64encode(raw).decode()
            path.write_text(json.dumps(obj))
            assert get(lib, root, 'identity')[0] < 0, field
            assert put(lib, root, 'other', b'no-overwrite') < 0
        obj=json.loads(saved);obj['macosUserSecrets']['records'].pop('identity')
        path.write_text(json.dumps(obj));assert get(lib,root,'identity')[0]<0
        obj=json.loads(saved);obj['macosUserSecrets']['scope']='service'
        path.write_text(json.dumps(obj));assert get(lib,root,'identity')[0]<0
        path.write_bytes(b'{truncated');assert get(lib,root,'identity')[0]<0
        path.write_bytes(saved)
        path.chmod(0o644); assert get(lib, root, 'identity')[0] < 0
        path.chmod(0o600)
        backup=root/'hold';path.rename(backup);path.symlink_to(backup)
        assert get(lib,root,'identity')[0]<0 and put(lib,root,'other',b'no')<0
        path.unlink();backup.rename(path)
        subprocess.run(['chmod','+a','everyone allow read',str(path)],check=True)
        assert get(lib,root,'identity')[0]<0
        subprocess.run(['chmod','-N',str(path)],check=True)
        other=Path(parent)/'other'
        assert put(lib,other,'identity',b'another-fixture')==0
        assert transform(lib,other,encrypted)[0]<0
        obj=json.loads(saved);obj['macosUserSecrets']['enclave']=json.loads((other/'settings.json').read_bytes())['macosUserSecrets']['enclave']
        path.write_text(json.dumps(obj));assert get(lib,root,'identity')[0]<0
        path.write_bytes(saved)
        exe=LIBRARY.parent.parent/'bin/MacSettingsCoordinationTests'
        writer=subprocess.Popen([str(exe),str(root)])
        processes=[multiprocessing.get_context('spawn').Process(target=concurrent,args=(root,i)) for i in range(6)]
        for p in processes:p.start()
        for p in processes:p.join(30);assert p.exitcode==0
        assert writer.wait(30)==0
        for i in range(6):assert get(lib,root,f'parallel-{i}')==(0,f'fixture-{i}'.encode())
        assert json.loads(path.read_bytes())['theme']=={'mode':'100'}
        assert path.stat().st_mode & 0o777 == 0o600
        code=f'import sys;sys.path.insert(0,{str(Path(__file__).parent)!r});from MacUserVaultTests import *;assert get(api(),{str(root)!r},"identity")== (0,{secret!r})'
        subprocess.run(['python3','-c',code],check=True)
        assert not list(root.glob('.settings-*'))

        # Real v1 archive, entirely synthetic. Upgrade all records and saved proxy profiles.
        fixture=ctypes.CDLL(str(LIBRARY.parent.parent/'secure-vault-diagnosis/libletsassist_legacy_fixture.dylib'))
        fixture.la_test_legacy_create.argtypes=[ctypes.c_char_p]
        legacy=Path(parent)/'legacy'
        assert fixture.la_test_legacy_create(os.fsencode(legacy))==0
        oldfile=legacy/'user-secrets/credentials.vault'
        oldraw=oldfile.read_bytes()
        oldsettings=(legacy/'settings.json').read_bytes()
        oldpassword=json.loads(oldsettings)['proxy']['passwordProtected'].encode()
        assert get(lib,legacy,'device-signing')==(0,bytes(range(32)))
        assert not oldfile.exists()
        current=json.loads((legacy/'settings.json').read_bytes())
        assert current['theme']=={'mode':'dark'} and current['recentTargets']==['fixture-peer']
        assert 'proxy-encryption' not in current['macosUserSecrets']['records']
        assert json.loads(get(lib,legacy,'netbird.configuration-v1')[1])==config
        for v in [current['proxy']['passwordProtected'],current['proxy']['systemPasswordProtected']]+[p['passwordProtected'] for p in current['proxy']['manualProfiles'].values()]:
            assert v.startswith('mac-se-v2:')
            assert transform(lib,legacy,v.encode())==(0,b'synthetic-proxy-password')
        assert transform(lib,legacy,oldpassword)==(0,b'synthetic-proxy-password') # startup's cached configuration
        oldfile.write_bytes(oldraw);oldfile.chmod(0o600)
        assert get(lib,legacy,'device-signing')==(0,bytes(range(32))) and not oldfile.exists()
        broken=Path(parent)/'broken'
        assert fixture.la_test_legacy_create(os.fsencode(broken))==0
        before=(broken/'user-secrets/credentials.vault').read_bytes()
        bad=json.loads((broken/'settings.json').read_bytes());bad['proxy']['passwordProtected']='mac-keychain-v1:AAAA'
        (broken/'settings.json').write_text(json.dumps(bad))
        assert get(lib,broken,'device-signing')[0]<0
        assert (broken/'user-secrets/credentials.vault').read_bytes()==before
        assert 'macosUserSecrets' not in json.loads((broken/'settings.json').read_bytes())
        for invalid in [42, {'manualProfiles': []}, {'passwordProtected': 42}]:
            bad['proxy']=invalid
            (broken/'settings.json').write_text(json.dumps(bad))
            assert get(lib,broken,'device-signing')[0]<0
            assert (broken/'user-secrets/credentials.vault').read_bytes()==before
            assert 'macosUserSecrets' not in json.loads((broken/'settings.json').read_bytes())
    print('PASS: hardware per-value encryption; identity/NetBird/proxy v1 migration and crash recovery; no master key; lazy legacy aliases; shared Pascal/native concurrent writes; private permissions; tamper/ACL/symlink rejection')

if __name__ == '__main__':
    main()
