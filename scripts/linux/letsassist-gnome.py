#!/usr/bin/env python3
"""GNOME adapters: bounded caller-owned commands; no Shell.Eval or extensions."""
import hashlib
import json
import math
import sys

def key(value):
    return hashlib.sha256(value.encode('utf-8')).hexdigest()[:24]

def monitor_map(state):
    return {tuple(spec): modes for spec,modes,properties in state[1]}

def normalize(state):
    layout_mode=state[3].get('layout-mode',1)
    if layout_mode not in (1,2):raise ValueError('Unknown GNOME monitor layout mode')
    physical=monitor_map(state);outputs=[]
    for x,y,scale,transform,primary,specs,properties in state[2]:
        if not math.isfinite(scale) or not .25<=scale<=8 or transform not in range(8):
            raise ValueError('Invalid GNOME monitor geometry')
        for spec in specs:
            modes=[];current=''
            for ident,w,h,refresh,preferred,scales,props in physical[tuple(spec)]:
                if not any(abs(float(s)-scale)<.0001 for s in scales):continue
                safe=key(ident)
                modes.append({'id':safe,'size':{'width':w,'height':h},'refreshRate':refresh})
                if props.get('is-current',False):current=safe
            if not current:raise ValueError('Current GNOME mode missing')
            outputs.append({'id':int(key(spec[0])[:7],16),'name':spec[0],'connected':True,'enabled':True,
                'currentModeId':current,'modes':modes,'pos':{'x':x,'y':y},'scale':scale if layout_mode==1 else 1.0,
                'rotation':1<<(transform%4)})
    return {'outputs':outputs}

def configuration(state,connector,chosen):
    # Preserve every other monitor, mirror assignment, scale, transform,
    # primary flag and layout mode. Reject stale/unsupported identifiers.
    normalize(state);physical=monitor_map(state);result=[];matches=0
    for x,y,scale,transform,primary,specs,properties in state[2]:
        monitors=[]
        for spec in specs:
            modes=physical[tuple(spec)];is_target=spec[0]==connector
            if is_target:
                matches+=1
                if len(specs)!=1:raise ValueError('Mirrored GNOME mode changes are unavailable')
                selected=[m for m in modes if key(m[0])==chosen and any(abs(float(s)-scale)<.0001 for s in m[5])]
            else:selected=[m for m in modes if m[6].get('is-current',False)]
            if len(selected)!=1:raise ValueError('GNOME monitor mode is stale or ambiguous')
            monitor_properties={}
            original_properties=next(p for original_spec,m,p in state[1] if tuple(original_spec)==tuple(spec))
            if 'is-underscanning' in original_properties:monitor_properties['underscanning']=original_properties['is-underscanning']
            if 'color-mode' in original_properties:monitor_properties['color-mode']=original_properties['color-mode']
            monitors.append((spec[0],selected[0][0],monitor_properties))
        result.append((x,y,scale,transform,primary,monitors))
    if matches!=1:raise ValueError('GNOME monitor is missing or ambiguous')
    return result

def display_connection():
    from gi.repository import Gio
    return Gio.bus_get_sync(Gio.BusType.SESSION,None)

def current_state(bus):
    return bus.call_sync('org.gnome.Mutter.DisplayConfig','/org/gnome/Mutter/DisplayConfig',
        'org.gnome.Mutter.DisplayConfig','GetCurrentState',None,None,0,2000,None).unpack()

def wallpaper(command,payload,settings=None):
    from gi.repository import Gio,GLib
    if settings is None:
        schema=Gio.SettingsSchemaSource.get_default().lookup('org.gnome.desktop.background',True)
        if schema is None:raise ValueError('GNOME background settings unavailable')
        settings=Gio.Settings.new_full(schema,None,None)
    keys=[k for k in ('picture-uri','picture-uri-dark','picture-options') if k in settings.list_keys()]
    if 'picture-uri' not in keys:raise ValueError('GNOME wallpaper key missing')
    if command=='probe':return {'available':all(settings.is_writable(k) for k in keys)}
    if command=='snapshot':
        values={k:{'value':settings.get_value(k).print_(True),
                   'user':settings.get_user_value(k).print_(True) if settings.get_user_value(k) is not None else None} for k in keys}
        return {'version':1,'desktopId':0,'plugin':'gnome','activity':'gnome','gnomeValues':values}
    saved=payload['gnomeValues'];uri=payload['assetURI']
    if set(saved)!=set(keys) or not uri.startswith('file:///'):raise ValueError('Invalid GNOME wallpaper journal')
    expected={k:('zoom' if k=='picture-options' else uri) for k in keys}
    if command=='hide':
        if any(settings.get_value(k).print_(True)!=saved[k]['value'] for k in keys):
            raise ValueError('GNOME wallpaper changed before override')
        settings.delay()
        for k in keys:
            if not settings.set_string(k,expected[k]):raise ValueError('GNOME wallpaper setting is locked')
        settings.apply();Gio.Settings.sync();return {'status':'hidden'}
    if command!='restore':raise ValueError('Unknown GNOME wallpaper operation')
    owned=any(settings.get_string(k)==uri for k in keys if k!='picture-options')
    settings.delay()
    if owned:
        for k in keys:
            if settings.get_string(k)!=expected[k]:continue
            value=saved[k]['user']
            if value is None:settings.reset(k)
            elif not settings.set_value(k,GLib.Variant.parse(GLib.VariantType.new('s'),value,None,None)):
                raise ValueError('GNOME wallpaper restore is locked')
        settings.apply();Gio.Settings.sync()
    return {'status':'restored' if owned else 'preserved'}

def main():
    from gi.repository import GLib
    command=sys.argv[1]
    if command=='wallpaper' and len(sys.argv)==4:
        print(json.dumps(wallpaper(sys.argv[2],json.loads(sys.argv[3]))));return
    bus=display_connection();state=current_state(bus)
    if command=='display-read':print(json.dumps(normalize(state)));return
    if command!='display-set' or len(sys.argv)!=4:raise ValueError('Unknown GNOME command')
    monitors=configuration(state,sys.argv[2],sys.argv[3])
    monitors=[(x,y,scale,transform,primary,[(name,mode,{k:GLib.Variant('b' if k=='underscanning' else 'u',v) for k,v in props.items()}) for name,mode,props in items]) for x,y,scale,transform,primary,items in monitors]
    properties={}
    if state[3].get('supports-changing-layout-mode',False):
        properties['layout-mode']=GLib.Variant('u',state[3].get('layout-mode',1))
    # Verify first (0), then apply temporarily (1), never persistent (2).
    for method in (0,1):
        args=GLib.Variant('(uua(iiduba(ssa{sv}))a{sv})',(state[0],method,monitors,properties))
        bus.call_sync('org.gnome.Mutter.DisplayConfig','/org/gnome/Mutter/DisplayConfig',
            'org.gnome.Mutter.DisplayConfig','ApplyMonitorsConfig',args,None,0,2000,None)
    print('{}')

if __name__=='__main__':
    try:main()
    except Exception as error:
        print('GNOME desktop operation failed: '+str(error),file=sys.stderr);sys.exit(1)
