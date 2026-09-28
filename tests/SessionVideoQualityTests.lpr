program SessionVideoQualityTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistLog, LetsAssistProtocol, LetsAssistSessionVideoQuality, LetsAssistSessionTelemetry,
  LetsAssistVideoEncodingPipeline;
type TPeer=class
  Messages:Integer;
  Last,Logs:string;
  SendOK,FailApply:Boolean;
  Applied:Integer;
  Profile:TVideoQualityProfile;
  function Send(const Message:UTF8String):Boolean;
  procedure Apply(Value:TVideoQualityProfile);
  procedure Log(Level:TLogLevel;const Message:string);
end;
procedure Check(Value:Boolean;const Message:string);
begin if not Value then raise Exception.Create(Message);end;
function TPeer.Send(const Message:UTF8String):Boolean;
begin Inc(Messages);Last:=Message;Result:=SendOK;end;
procedure TPeer.Apply(Value:TVideoQualityProfile);
begin if FailApply then raise Exception.Create('encoder unavailable');Inc(Applied);Profile:=Value;end;
procedure TPeer.Log(Level:TLogLevel;const Message:string);
begin Logs:=Logs+Message+LineEnding;end;
var P:TPeer;Q:TSessionVideoQuality;Before:Integer;
begin
  P:=TPeer.Create;Q:=TSessionVideoQuality.Create(@P.Send,@P.Apply,@P.Log);
  try
    P.SendOK:=True;
    Check(not Q.Request(False,vqpBalanced,100),'Unnegotiated request');
    Check(not Q.Request(True,vqpQuality,100),'Redundant request');
    P.SendOK:=False;Check(not Q.Request(True,vqpBalanced,100) and not Q.Pending,'Failed send');
    P.SendOK:=True;Check(Q.Request(True,vqpBalanced,0) and Q.Pending,'Tick zero pending');
    Check((P.Last='balanced') and (Q.Profile=vqpQuality),'Selection before acknowledgement');
    Before:=P.Messages;Check(not Q.Request(True,vqpDataSaver,1) and (P.Messages=Before),'Concurrent command');
    Q.Receive(False,False,'ok:balanced');Check(Q.Pending,'Unnegotiated confirmation');
    Q.Receive(True,False,'ok:data-saver');Check(Q.Pending,'Wrong confirmation');
    Check(not Q.Receive(True,False,'ok:balanced'),'Successful confirmation warning');
    Check(not Q.Pending and (Q.Profile=vqpBalanced),'Confirmed selection');
    Q.Request(True,vqpDataSaver,100);
    Check(Q.Receive(True,False,'error') and not Q.Pending and (Q.Profile=vqpBalanced),'Error preserves selection');
    Q.Request(True,vqpDataSaver,100);Q.Poll(10100);Check(Q.Pending,'Deadline boundary');
    Q.Poll(10101);Check(not Q.Pending and (Pos('timed out',P.Logs)>0),'Command timeout');
    Q.Receive(True,False,'ok:data-saver');Check(Q.Profile=vqpBalanced,'Late confirmation');
    Q.Request(True,vqpDataSaver,100);Q.Reset;
    Check(not Q.Pending and (Q.Profile=vqpQuality),'New session reset');
    Before:=P.Messages;Q.Receive(True,True,'ok:quality');Q.Receive(True,True,'invalid');
    Q.Receive(False,True,'data-saver');Check((P.Messages=Before) and (P.Applied=0),'Invalid receiver commands');
    Q.Receive(True,True,'data-saver');
    Check((P.Profile=vqpDataSaver) and (Q.Profile=vqpDataSaver) and (P.Last='ok:data-saver'),'Receiver applies then confirms');
    P.FailApply:=True;Q.Receive(True,True,'quality');
    Check((P.Last='error') and (Q.Profile=vqpDataSaver),'Receiver failure');
    P.FailApply:=False;Q.Receive(True,True,'quality');Check(Q.Profile=vqpQuality,'Receiver recovery');
    Check(VideoQualityProxyLabel(0,0)='--/--','Unknown proxy flags');
    Check(VideoQualityProxyLabel(LETSASSIST_CAPABILITY_PROXY_STATUS or LETSASSIST_CAPABILITY_PROXY_ENABLED,
      LETSASSIST_CAPABILITY_PROXY_STATUS)='YES/NO','Proxy peer/local order');
    Check((VideoQualityRendezvousLabel('Nostr relay')='Nostr') and
      (VideoQualityRendezvousLabel('ntfy fallback')='Ntfy') and (VideoQualityRendezvousLabel('')='--'),'Route labels');
    WriteLn('PASS shared quality requests, capabilities, confirmations, errors, timeout, reset and telemetry');
  finally Q.Free;P.Free;end;
end.
