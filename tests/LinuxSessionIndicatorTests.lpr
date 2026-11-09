program LinuxSessionIndicatorTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,Controls,SysUtils,LinuxScreenCapture,LinuxSessionIndicator;
function SetEnv(Name,Value:PChar;Overwrite:LongInt):LongInt;cdecl;external 'c' name 'setenv';
procedure CheckDesktop(const Desktop:string;Overlay:Boolean);
var Access:TLinuxDesktopAccess;Indicator:TLinuxSessionIndicator;Host:TForm;Helper,Binary:string;
begin
 SetEnv('XDG_CURRENT_DESKTOP',PChar(Desktop),1);
 SetEnv('XDG_SESSION_DESKTOP','',1);SetEnv('DESKTOP_SESSION','',1);
 Binary:=ExtractFilePath(ParamStr(0));
 Helper:=Binary+'deliberately-missing-banner-helper.py';
 if Overlay then Helper:=Binary+'configure-linux-banner-rule.py';
 Host:=TForm.CreateNew(nil);Access:=nil;Indicator:=nil;
 try
  Access:=TLinuxDesktopAccess.Create(Binary+'libletsassist_capture.so');
  Indicator:=TLinuxSessionIndicator.Create(Access,Helper,Host);
  if (Indicator.Window<>nil)<>Overlay then raise Exception.Create('Wrong session overlay policy: '+Desktop);
  if (Host.FindComponent('LinuxReceiverControl')<>nil)=Overlay then
   raise Exception.Create('Wrong main-window safety control policy: '+Desktop);
 finally Indicator.Free;Access.Free;Host.Free;end;
end;
begin
 Application.Initialize;
 CheckDesktop('ubuntu:GNOME',False);
 CheckDesktop('',False);
 CheckDesktop('sway',False);
 CheckDesktop('KDE',True);
 WriteLn('PASS native indicator construction: only KDE requires the banner helper; GNOME/unknown desktops use main-window controls');
end.
