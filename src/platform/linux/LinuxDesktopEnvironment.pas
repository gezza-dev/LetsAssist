unit LinuxDesktopEnvironment;
{$mode objfpc}{$H+}
interface
function LinuxIsGnome:Boolean;
function LinuxIsKDE:Boolean;
function LinuxGnomeHelper:string;
implementation
uses SysUtils;
function HasDesktop(const Name:string):Boolean;
var Value:string;
begin
 Value:=':'+UpperCase(GetEnvironmentVariable('XDG_CURRENT_DESKTOP'))+':';
 Result:=Pos(':'+Name+':',Value)>0;
end;
function LinuxIsGnome:Boolean;begin Result:=HasDesktop('GNOME');end;
function LinuxIsKDE:Boolean;begin Result:=HasDesktop('KDE');end;
function LinuxGnomeHelper:string;
begin Result:=ExtractFilePath(ParamStr(0))+'letsassist-gnome.py';end;
end.
