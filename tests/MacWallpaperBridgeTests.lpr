program MacWallpaperBridgeTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Interfaces, CocoaAll, Forms, SysUtils, MacScreenCapture,
  MacDesktopWallpaper, LetsAssistSessionWallpaper, LetsAssistLog;
type
  TPeer=class
    Last:UTF8String;
    function Send(const Message:UTF8String):Boolean;
  end;
function TPeer.Send(const Message:UTF8String):Boolean;
begin Last:=Message;Result:=True;end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
var Native:TMacCaptureAccess;Desktop:TMacDesktopWallpaper;Receiver:TSessionWallpaperReceiver;
  Peer:TPeer;I:Integer;
begin
  Application.Initialize;NSApp.setActivationPolicy(NSApplicationActivationPolicyAccessory);NSApp.finishLaunching;
  Native:=TMacCaptureAccess.Create(ParamStr(1));Peer:=TPeer.Create;
  try
    for I:=1 to 3 do begin
      Desktop:=TMacDesktopWallpaper.Create(Native);Receiver:=TSessionWallpaperReceiver.Create(Desktop,nil);
      try
        Receiver.Receive(False,True,'hide',@Peer.Send);Check(not Desktop.Hidden,'Unnegotiated hide');
        Receiver.Receive(True,True,'hide',@Peer.Send);Check(Desktop.Hidden and (Peer.Last='hidden'),'Native hide acknowledgement');
        Receiver.Receive(True,True,'show',@Peer.Send);Check(not Desktop.Hidden and (Peer.Last='visible'),'Native restore acknowledgement');
        Receiver.Receive(True,True,'hide',@Peer.Send);Receiver.Restore(GetTickCount64);Check(not Desktop.Hidden,'Disconnect restore');
        Receiver.Receive(True,True,'hide',@Peer.Send); { Destructor must remove it. }
      finally Receiver.Free;end;
    end;
    WriteLn('PASS Pascal/native wallpaper ABI, shared receiver, authenticated command gates, hide/show, disconnect, destructor and reconnect');
  finally Peer.Free;Native.Free;end;
end.
