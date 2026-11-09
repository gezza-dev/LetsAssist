program LinuxDesktopEnvironmentTests;
{$mode objfpc}{$H+}
uses SysUtils,LinuxDesktopEnvironment;
function SetEnv(Name,Value:PChar;Overwrite:LongInt):LongInt;cdecl;external 'c' name 'setenv';
procedure CheckDesktop(const Current,Session,Legacy:string;Gnome,KDE:Boolean);
begin
 if (SetEnv('XDG_CURRENT_DESKTOP',PChar(Current),1)<>0) or
    (SetEnv('XDG_SESSION_DESKTOP',PChar(Session),1)<>0) or
    (SetEnv('DESKTOP_SESSION',PChar(Legacy),1)<>0) then
  raise Exception.Create('Cannot prepare desktop fixture');
 if (LinuxIsGnome<>Gnome) or (LinuxIsKDE<>KDE) then
  raise Exception.Create('Wrong desktop classification: '+Current+'/'+Session+'/'+Legacy);
end;
begin
 { Repeated libc changes must be visible even after its environment array moves. }
 CheckDesktop('KDE','','',False,True);
 CheckDesktop('ubuntu:GNOME','','',True,False);
 CheckDesktop('gnome:GNOME-Classic','','',True,False);
 CheckDesktop('','','ubuntu',True,False);
 CheckDesktop('','gnome-wayland','',True,False);
 CheckDesktop('','plasma','',False,True);
 CheckDesktop('sway','ubuntu','',False,False);
 CheckDesktop('NOTGNOME:NOTKDE','','',False,False);
 CheckDesktop('','','',False,False);
 WriteLn('PASS desktop detection: native environment changes, GNOME/KDE, session fallbacks and unknown desktops');
end.
