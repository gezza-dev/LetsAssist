program SessionWallpaperTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistLog, LetsAssistSessionWallpaper, LetsAssistDesktopWallpaper;
type
  TPeer=class
    Last,Logs:string;
    Sends:Integer;
    SendOK:Boolean;
    function Send(const Message:UTF8String):Boolean;
    procedure Log(Level:TLogLevel;const Message:string);
  end;
type
  TFakeDesktop=class(TDesktopWallpaperControl)
    Value,FailHide,FailRestore:Boolean;
    Changes,Restores:Integer;
    function GetHidden:Boolean;override;
    procedure Hide;override;
    procedure Restore;override;
  end;
function TFakeDesktop.GetHidden:Boolean;
begin Result:=Value;end;
procedure TFakeDesktop.Hide;
begin
  if FailHide then raise Exception.Create('fixture hide failure');
  if not Value then Inc(Changes);Value:=True;
end;
procedure TFakeDesktop.Restore;
begin
  Inc(Restores);
  if FailRestore then raise Exception.Create('fixture restore failure');
  Value:=False;
end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
function TPeer.Send(const Message:UTF8String):Boolean;
begin Inc(Sends);Last:=Message;Result:=SendOK;end;
procedure TPeer.Log(Level:TLogLevel;const Message:string);
begin Logs:=Logs+Message+LineEnding;end;
var P:TPeer;W:TSessionWallpaperRequest;Count:Integer;
  Receiver:TSessionWallpaperReceiver;Desktop:TFakeDesktop;
begin
  P:=TPeer.Create;W:=TSessionWallpaperRequest.Create(@P.Send,@P.Log);
  try
    P.SendOK:=True;
    Check(not W.Request(False,True,100),'Unsupported peer accepted');
    Check(not W.Request(True,False,100),'No control grant accepted');
    Check(P.Sends=0,'Denied action reached transport');
    P.SendOK:=False;Check(not W.Request(True,True,100) and not W.Pending,'Failed send locked menu');
    P.SendOK:=True;Check(W.Request(True,True,0) and (P.Last='hide'),'Initial hide command');
    Count:=P.Sends;
    Check(not W.Hidden and not W.Available(True,True),'State changed before confirmation');
    Check(not W.Request(True,True,10) and (P.Sends=Count),'Duplicate request sent');
    Check(not W.Receive(False,'hidden') and W.Pending and not W.Hidden,'Unnegotiated reply accepted');
    Check(not W.Receive(True,'invalid') and W.Pending,'Invalid reply clears pending request');
    Check(not W.Receive(True,'hidden') and W.Hidden and not W.Pending,'Hide confirmation');
    Check(W.Request(True,True,100) and (P.Last='show'),'Restore command');
    Check(W.Receive(True,'error') and W.Hidden and not W.Pending,'Remote failure must preserve acknowledged state');
    Check(W.Request(True,True,200),'Retry after remote failure');
    Check(not W.Receive(True,'visible') and not W.Hidden,'Visible acknowledgement');
    Check(W.Request(True,True,1000),'Timeout setup');
    W.Poll(11000);Check(W.Pending,'Premature timeout');
    W.Poll(11001);Check(not W.Pending and W.Available(True,True),'Timeout leaves menu disabled');
    Check(Pos('Wallpaper command confirmation timed out',P.Logs)>0,'Original timeout log missing');
    { Preserve Windows late-ack behaviour within the same authenticated session. }
    Check(not W.Receive(True,'hidden') and W.Hidden,'Late acknowledgement lost');
    Check(W.Request(True,True,12000),'Pending disconnect setup');
    W.Reset;Check(not W.Pending and not W.Hidden,'State leaked across sessions');
    Check(not W.Receive(False,'hidden') and not W.Hidden,'Disconnected reply accepted');
    Check(W.Request(True,True,13000) and (P.Last='hide'),'Reconnect did not reset command');
    W.Poll(1);Check(not W.Pending,'Clock rollback leaves menu locked');
    Desktop:=TFakeDesktop.Create;Receiver:=TSessionWallpaperReceiver.Create(Desktop,@P.Log);
    try
      Count:=P.Sends;
      Receiver.Receive(False,True,'hide',@P.Send);
      Receiver.Receive(True,False,'hide',@P.Send);
      Receiver.Receive(True,True,'hidden',@P.Send);
      Check((P.Sends=Count) and not Desktop.Hidden,'Receiver gate/invalid command');
      Receiver.Receive(True,True,'hide',@P.Send);
      Check(Desktop.Hidden and (P.Last='hidden'),'Receiver hide/ack');
      Receiver.Receive(True,True,'hide',@P.Send);
      Check(Desktop.Changes=1,'Receiver duplicate hide changes desktop');
      Desktop.FailRestore:=True;
      Receiver.Receive(True,True,'show',@P.Send);
      Check(Desktop.Hidden and (P.Last='error'),'Failed restore acknowledged');
      Receiver.Restore(100);Count:=Desktop.Restores;
      Receiver.Restore(10099);Check(Desktop.Restores=Count,'Restore retry not bounded');
      Desktop.FailRestore:=False;Receiver.Restore(10100);
      Check(not Desktop.Hidden,'Disconnect restore retry failed');
      Desktop.FailHide:=True;Receiver.Receive(True,True,'hide',@P.Send);
      Check(not Desktop.Hidden and (P.Last='error'),'Failed hide acknowledged');
      Desktop.FailHide:=False;Receiver.Receive(True,True,'hide',@P.Send);
      Receiver.Receive(True,True,'show',@P.Send);
      Check(not Desktop.Hidden and (P.Last='visible'),'Receiver show/ack');
      Receiver.Receive(True,True,'hide',@P.Send);Receiver.Restore(20000);
      Check(not Desktop.Hidden,'New session/disconnect left desktop hidden');
      Check(Pos('Desktop wallpaper session override restored',P.Logs)>0,'Original restore log lost');
    finally Receiver.Free;end;
    Receiver:=TSessionWallpaperReceiver.Create(nil,@P.Log);
    try Receiver.Receive(True,True,'hide',@P.Send);Check(P.Last='error','Unavailable backend');
    finally Receiver.Free;end;
    WriteLn('PASS receiver: gate, hide/show, duplicates, unavailable/failing backend, bounded restore retry, reconnect');
    WriteLn('PASS shared wallpaper requests: permission/capability, hide/show, failed send, duplicate, ack/error, timeout, late ack and reconnect reset');
  finally W.Free;P.Free;end;
end.
