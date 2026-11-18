#!/usr/bin/env python3
"""Package/session fixtures; never access the real compositor or user profile."""
import contextlib
import importlib.util
import io
import os
from pathlib import Path
import queue
import platform
import shutil
import stat
import subprocess
import tempfile
import threading
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('receiver_setup', ROOT/'scripts/linux/setup-linux-receiver.py')
setup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(setup)


class SessionTests(unittest.TestCase):
    def test_root_never_creates_a_rule(self):
        with patch.object(setup.os, 'geteuid', return_value=0), patch.object(setup, 'kwin_running') as kwin, patch.object(setup.subprocess, 'run') as run:
            setup.setup_session()
        kwin.assert_not_called()
        run.assert_not_called()

    def test_non_kde_session_is_unchanged(self):
        with patch.object(setup.os, 'geteuid', return_value=1001), patch.object(setup, 'kwin_running', return_value=False), patch.object(setup.subprocess, 'run') as run:
            setup.setup_session()
        run.assert_not_called()

    def test_kde_uses_the_existing_rule_helper_and_xdg_paths(self):
        with patch.object(setup.os, 'geteuid', return_value=1001), patch.object(setup, 'kwin_running', return_value=True), patch.object(setup.subprocess, 'run') as run, patch.dict(os.environ, {'XDG_CONFIG_HOME':'/home/test/private-config', 'XDG_STATE_HOME':'/home/test/private-state'}):
            setup.setup_session()
        args, kwargs = run.call_args
        self.assertEqual(args[0], ['/usr/bin/python3','-I',str(setup.RULE_HELPER),'--apply-indicators'])
        self.assertEqual(kwargs['env']['XDG_CONFIG_HOME'], '/home/test/private-config')
        self.assertEqual(kwargs['env']['XDG_STATE_HOME'], '/home/test/private-state')
        self.assertEqual(kwargs['env']['XDG_CURRENT_DESKTOP'], 'KDE')


class InstallerTests(unittest.TestCase):
    def test_requires_root_before_enumerating_profiles(self):
        with patch.object(setup.os, 'geteuid', return_value=1001), patch.object(setup, 'active_accounts') as accounts:
            with self.assertRaises(RuntimeError):
                setup.setup_installed_users()
        accounts.assert_not_called()

    def test_drops_privileges_and_uses_the_user_manager(self):
        accounts = [(SimpleNamespace(pw_name='alice',pw_dir='/home/alice'), Path('/run/user/1001')),
                    (SimpleNamespace(pw_name='bob',pw_dir='/home/bob'), Path('/run/user/1002'))]
        with patch.object(setup.os, 'geteuid', return_value=0), patch.object(setup, 'active_accounts', return_value=accounts), patch.object(setup.subprocess, 'run') as run, patch.dict(os.environ, {'HOME':'/root','LD_PRELOAD':'untrusted','SUDO_USER':'wrong-user'}):
            setup.setup_installed_users()
        self.assertEqual(run.call_count,2)
        for call, (account,runtime) in zip(run.call_args_list,accounts):
            command = call.args[0]
            self.assertEqual(command[:4], ['/usr/sbin/runuser','-u',account.pw_name,'--'])
            self.assertIn('/usr/bin/systemd-run',command)
            self.assertIn('--user',command)
            self.assertEqual(command[-4:],['/usr/bin/python3','-I',setup.INSTALLED_HELPER,'--session'])
            env = call.kwargs['env']
            self.assertEqual(env['HOME'], account.pw_dir)
            self.assertEqual(env['DBUS_SESSION_BUS_ADDRESS'], 'unix:path='+str(runtime/'bus'))
            self.assertNotIn('LD_PRELOAD', env)
            self.assertNotIn('SUDO_USER', env)
            self.assertNotIn('XDG_CONFIG_HOME', env)  # Inherited from the user manager instead.
            self.assertEqual(call.kwargs['cwd'], '/')

    def test_offline_install_does_not_touch_profiles(self):
        with patch.object(setup.os, 'geteuid', return_value=0), patch.object(setup, 'active_accounts', return_value=[]), patch.object(setup.subprocess, 'run') as run:
            setup.setup_installed_users()
        run.assert_not_called()

    def test_unavailable_manager_defers_without_breaking_install(self):
        accounts = [(SimpleNamespace(pw_name='alice',pw_dir='/home/alice'), Path('/run/user/1001'))]
        error = io.StringIO()
        with patch.object(setup.os, 'geteuid', return_value=0), patch.object(setup, 'active_accounts', return_value=accounts), patch.object(setup.subprocess, 'run', side_effect=subprocess.TimeoutExpired('fixture',50)), contextlib.redirect_stderr(error):
            setup.setup_installed_users()
        self.assertIn('deferred', error.getvalue())

    def test_only_private_owned_runtime_directories_and_sockets(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for name in ('0','1001','1002','1003','1004','1005','not-a-uid'):
                (root/name).mkdir()
            def metadata(path):
                uid = int(path.parent.name if path.name=='bus' else path.name)
                mode = stat.S_IFSOCK|0o600 if path.name=='bus' else stat.S_IFDIR|0o700
                if uid==1002:mode=stat.S_IFLNK|0o777
                if uid==1003:mode=stat.S_IFDIR|0o777
                if uid==1004 or (uid==1005 and path.name=='bus'):uid=9999
                return SimpleNamespace(st_uid=uid,st_mode=mode)
            with patch.object(Path,'lstat',metadata), patch.object(setup.pwd,'getpwuid',side_effect=lambda uid:SimpleNamespace(pw_uid=uid)):
                self.assertEqual([a.pw_uid for a,r in setup.active_accounts(root)],[1001])

    def test_postinst_other_operations_do_not_run_setup(self):
        result=subprocess.run(['/bin/sh',str(ROOT/'scripts/linux/debian/postinst'),'abort-upgrade'],capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(result.stdout,'')


class IsolatedKWinTests(unittest.TestCase):
    def test_real_rule_setup_is_idempotent_and_preserves_other_rules(self):
        from gi.repository import Gio, GLib
        executable=shutil.which('dbus-daemon') or str(ROOT/'artifacts'/('linux-'+platform.machine())/'dbus-fixture/root/usr/bin/dbus-daemon')
        daemon=subprocess.Popen([executable,'--session','--nofork','--print-address=1'],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True)
        address=daemon.stdout.readline().strip()
        ready=queue.Queue();calls=[]
        def serve():
            context=GLib.MainContext.new();context.push_thread_default()
            try:
                bus=Gio.DBusConnection.new_for_address_sync(address,Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT|Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,None,None)
                info=Gio.DBusNodeInfo.new_for_xml('<node><interface name="org.kde.KWin"><method name="reconfigure"/></interface></node>')
                def method(connection,sender,path,interface,name,parameters,invocation):
                    calls.append(name);invocation.return_value(GLib.Variant('()',()))
                bus.register_object('/KWin',info.interfaces[0],method,None,None)
                bus.call_sync('org.freedesktop.DBus','/org/freedesktop/DBus','org.freedesktop.DBus','RequestName',GLib.Variant('(su)',('org.kde.KWin',0)),None,0,1000,None)
                loop=GLib.MainLoop.new(context,False);ready.put(loop);loop.run();bus.close_sync(None)
            except BaseException as error:ready.put(error)
            finally:context.pop_thread_default()
        thread=threading.Thread(target=serve);thread.start();loop=ready.get(timeout=5)
        try:
            if isinstance(loop,BaseException):raise loop
            with tempfile.TemporaryDirectory() as temp:
                home=Path(temp);config=home/'config';config.mkdir();state=home/'state'
                tools=home/'tools';tools.mkdir()
                version=tools/'dpkg-query';version.write_text('#!/bin/sh\nprintf "4:6.7.5-0fixture\\n"\n');version.chmod(0o755)
                original='[General]\ncount=1\nrules=other-app\n\n[other-app]\nDescription=Preserve me\nwmclass=other-app\n'
                rules=config/'kwinrulesrc';rules.write_text(original)
                env={'HOME':temp,'XDG_CONFIG_HOME':str(config),'XDG_CONFIG_DIRS':str(config),
                     'XDG_STATE_HOME':str(state),'DBUS_SESSION_BUS_ADDRESS':address,'PATH':str(tools)+':/usr/bin:/bin'}
                with patch.dict(os.environ,env), patch.object(setup.os,'geteuid',return_value=1001), patch.object(setup,'RULE_HELPER',ROOT/'scripts/configure-linux-banner-rule.py'):
                    setup.setup_session()
                    installed=rules.read_text()
                    self.assertIn('Description=Preserve me',installed)
                    self.assertIn('wmclass=other-app',installed)
                    expected = ['other-app', 'letsassist-session-indicator']
                    expected += ['letsassist-screen-border-'+edge for edge in ('top','bottom','left','right')]
                    self.assertIn('rules='+','.join(expected)+'\n',installed)
                    for group in expected[1:]:
                        section = installed.split(f'[{group}]\n',1)[1].split('\n[',1)[0]
                        self.assertIn('excludefromcapture=true\n',section)
                        self.assertIn('excludefromcapturerule=2\n',section)
                    backups=list((state/'LetsAssist/private-backups/kde-banner-rule').iterdir())
                    self.assertEqual(len(backups),1)
                    self.assertEqual(backups[0].read_text(),original)
                    self.assertEqual(backups[0].stat().st_mode & 0o777,0o600)
                    setup.setup_session()
                    self.assertEqual(rules.read_text(),installed)
                    self.assertEqual(len(list(backups[0].parent.iterdir())),1)
                    self.assertEqual(calls,['reconfigure'])
                    collision=installed.replace('LetsAssist local session indicator capture exclusion','Unrelated owner')
                    rules.write_text(collision)
                    with self.assertRaises(subprocess.CalledProcessError):setup.setup_session()
                    self.assertEqual(rules.read_text(),collision)
        finally:
            if not isinstance(loop,BaseException):loop.quit()
            thread.join(timeout=5);daemon.terminate();daemon.wait(timeout=5);daemon.stdout.close()


if __name__=='__main__':
    unittest.main()
