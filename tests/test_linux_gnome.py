#!/usr/bin/env python3
"""Pure monitor fixtures and in-memory GSettings; no live desktop mutation."""
import importlib.util
import os
import unittest
import subprocess
import threading
import queue
import shutil
import platform
from pathlib import Path
os.environ['GSETTINGS_BACKEND']='memory'
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('gnome',ROOT/'scripts/linux/letsassist-gnome.py')
gnome=importlib.util.module_from_spec(spec);spec.loader.exec_module(gnome)

def state():
 a=('eDP-1','Vendor','Internal','one');b=('HDMI-1','Vendor','External','two')
 modes=[('1920x1200@60',1920,1200,60.,1.25,[1.,1.25,1.5],{'is-current':True}),('1280x800@60',1280,800,60.,1.25,[1.,1.25],{})]
 return (7,[(a,modes,{}),(b,[('1920x1080@60',1920,1080,60.,1.,[1.],{'is-current':True})],{})],
  [(0,0,1.25,0,True,[a],{}),(1536,0,1.,0,False,[b],{})],{'layout-mode':1})
class DisplayTests(unittest.TestCase):
 def test_catalog_and_other_monitor_preserved(self):
  s=state();catalog=gnome.normalize(s)['outputs'];self.assertEqual(len(catalog),2)
  first=catalog[0];self.assertEqual(first['scale'],1.25)
  selected=gnome.key('1280x800@60');config=gnome.configuration(s,'eDP-1',selected)
  self.assertEqual(config[0][5][0][1],'1280x800@60');self.assertEqual(config[0][:5],s[2][0][:5])
  self.assertEqual(config[1][5][0][1],'1920x1080@60');self.assertEqual(config[1][:5],s[2][1][:5])
 def test_missing_or_stale_mode_rejected(self):
  for connector,mode in [('eDP-1','bad'),('missing',gnome.key('1280x800@60'))]:
   with self.assertRaises(ValueError):gnome.configuration(state(),connector,mode)
 def test_mirror_rejected(self):
  s=state();s[2][0][5].append(s[1][1][0])
  with self.assertRaises(ValueError):gnome.configuration(s,'eDP-1',gnome.key('1280x800@60'))
 def test_physical_layout_preserved(self):
  s=state();s[3]['layout-mode']=2
  self.assertEqual(gnome.normalize(s)['outputs'][0]['scale'],1.0)
  self.assertEqual(gnome.configuration(s,'eDP-1',gnome.key('1280x800@60'))[0][2],1.25)
 def test_invalid_scale_rejected(self):
  s=state();l=list(s[2][0]);l[2]=float('nan');s[2][0]=tuple(l)
  with self.assertRaises(ValueError):gnome.normalize(s)
class DisplayDBusTests(unittest.TestCase):
 def test_real_helper_preserves_monitor_configuration(self):
  from gi.repository import Gio,GLib
  executable=shutil.which('dbus-daemon') or str(ROOT/'artifacts'/('linux-'+platform.machine())/'dbus-fixture/root/usr/bin/dbus-daemon')
  if not Path(executable).is_file():raise RuntimeError('Install dbus-daemon for the isolated GNOME fixture')
  daemon=subprocess.Popen([executable,'--session','--nofork','--print-address=1'],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True)
  address=daemon.stdout.readline().strip();ready=queue.Queue();calls=[]
  xml='<node><interface name="org.gnome.Mutter.DisplayConfig"><method name="GetCurrentState"><arg direction="out" type="u"/><arg direction="out" type="a((ssss)a(siiddada{sv})a{sv})"/><arg direction="out" type="a(iiduba(ssss)a{sv})"/><arg direction="out" type="a{sv}"/></method><method name="ApplyMonitorsConfig"><arg direction="in" type="u"/><arg direction="in" type="u"/><arg direction="in" type="a(iiduba(ssa{sv}))"/><arg direction="in" type="a{sv}"/></method></interface></node>'
  def serve():
   context=GLib.MainContext.new();context.push_thread_default()
   try:
    bus=Gio.DBusConnection.new_for_address_sync(address,Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT|Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,None,None)
    info=Gio.DBusNodeInfo.new_for_xml(xml)
    def method(connection,sender,path,interface,name,parameters,invocation):
     if name=='GetCurrentState':
      serial,monitors,logical,props=state()
      monitors=[(spec,[(ident,w,h,hz,scale,scales,{k:GLib.Variant('b',v) for k,v in properties.items()}) for ident,w,h,hz,scale,scales,properties in modes],properties) for spec,modes,properties in monitors]
      invocation.return_value(GLib.Variant('(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssss)a{sv})a{sv})',(serial,monitors,logical,{'layout-mode':GLib.Variant('u',1)})))
     else:
      calls.append(parameters.unpack());invocation.return_value(GLib.Variant('()',()))
    bus.register_object('/org/gnome/Mutter/DisplayConfig',info.interfaces[0],method,None,None)
    bus.call_sync('org.freedesktop.DBus','/org/freedesktop/DBus','org.freedesktop.DBus','RequestName',GLib.Variant('(su)',('org.gnome.Mutter.DisplayConfig',0)),None,0,1000,None)
    loop=GLib.MainLoop.new(context,False);ready.put(loop);loop.run();bus.close_sync(None)
   except BaseException as error:ready.put(error)
   finally:context.pop_thread_default()
  thread=threading.Thread(target=serve);thread.start();loop=ready.get(timeout=5)
  try:
   if isinstance(loop,BaseException):raise loop
   env=dict(os.environ,DBUS_SESSION_BUS_ADDRESS=address)
   result=subprocess.run(['/usr/bin/python3',str(ROOT/'scripts/linux/letsassist-gnome.py'),'display-set','eDP-1',gnome.key('1280x800@60')],env=env,capture_output=True,text=True,timeout=8)
   self.assertEqual(result.returncode,0,result.stderr)
   self.assertEqual([c[1] for c in calls],[0,1]);self.assertTrue(all(c[0]==7 for c in calls))
   self.assertEqual(calls[1][2][1][5][0][1],'1920x1080@60')
  finally:
   if not isinstance(loop,BaseException):loop.quit()
   thread.join(timeout=5);daemon.terminate();daemon.wait(timeout=5);daemon.stdout.close()

class WallpaperTests(unittest.TestCase):
 def setUp(self):
  from gi.repository import Gio
  self.settings=Gio.Settings.new('org.gnome.desktop.background')
  for key,value in [('picture-uri','file:///original.png'),('picture-uri-dark','file:///dark.png'),('picture-options','scaled')]:
   self.settings.set_string(key,value)
  self.snapshot=gnome.wallpaper('snapshot',{},self.settings);self.snapshot['assetURI']='file:///tmp/letsassist-test.png'
 def test_hide_restore_both_themes(self):
  self.assertEqual(gnome.wallpaper('hide',self.snapshot,self.settings),{'status':'hidden'})
  self.assertEqual(self.settings.get_string('picture-uri-dark'),self.snapshot['assetURI'])
  self.assertEqual(gnome.wallpaper('restore',self.snapshot,self.settings),{'status':'restored'})
  self.assertEqual(self.settings.get_string('picture-uri'),'file:///original.png')
  self.assertEqual(self.settings.get_string('picture-uri-dark'),'file:///dark.png')
  self.assertEqual(self.settings.get_string('picture-options'),'scaled')
 def test_user_change_preserved(self):
  gnome.wallpaper('hide',self.snapshot,self.settings)
  self.settings.set_string('picture-uri','file:///user-new.png')
  self.settings.set_string('picture-uri-dark','file:///user-new-dark.png')
  self.assertEqual(gnome.wallpaper('restore',self.snapshot,self.settings),{'status':'preserved'})
  self.assertEqual(self.settings.get_string('picture-uri'),'file:///user-new.png')
 def test_snapshot_race_rejected(self):
  self.settings.set_string('picture-uri','file:///changed-before-hide.png')
  with self.assertRaises(ValueError):gnome.wallpaper('hide',self.snapshot,self.settings)
if __name__=='__main__':unittest.main()
