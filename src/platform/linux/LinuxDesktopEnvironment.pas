unit LinuxDesktopEnvironment;
{$mode objfpc}{$H+}
interface
function LinuxIsGnome:Boolean;
function LinuxIsKDE:Boolean;
function LinuxGnomeHelper:string;
implementation
uses SysUtils;
function NativeGetEnv(Name:PChar):PChar;cdecl;external 'c' name 'getenv';
function DesktopVariable(const Name:string):string;
var Value:PChar;
begin
 { Qt and native libraries update libc's environment. FPC 3.2.2 may keep
   reading the original environment array after libc reallocates it. }
 Value:=NativeGetEnv(PChar(Name));
 if Value=nil then Result:='' else Result:=UpperCase(Trim(StrPas(Value)));
end;
function HasDesktop(const Name:string):Boolean;
var Value:string;
begin
 Value:=DesktopVariable('XDG_CURRENT_DESKTOP');
 if Value<>'' then Exit(Pos(':'+Name+':',':'+Value+':')>0);
 Value:=DesktopVariable('XDG_SESSION_DESKTOP');
 if Value='' then Value:=DesktopVariable('DESKTOP_SESSION');
 if Name='GNOME' then
  Result:=(Value='GNOME') or (Value='UBUNTU') or (Value='GNOME-WAYLAND') or (Value='GNOME-XORG')
 else
  Result:=(Value='KDE') or (Value='PLASMA') or (Value='PLASMAWAYLAND') or (Value='PLASMAX11');
end;
function LinuxIsGnome:Boolean;begin Result:=HasDesktop('GNOME');end;
function LinuxIsKDE:Boolean;begin Result:=HasDesktop('KDE');end;
function LinuxGnomeHelper:string;
begin Result:=ExtractFilePath(ParamStr(0))+'letsassist-gnome.py';end;
end.
