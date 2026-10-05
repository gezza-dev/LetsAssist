program MacDiagnosticChannelTests;
{$mode objfpc}{$H+}{$interfaces corba}
uses cthreads, Interfaces, Forms, MacTransportPump, SysUtils, Classes, LetsAssistCrypto, LetsAssistProtocol,
 LetsAssistSession, LetsAssistSessionDiagnostics, LetsAssistLog, LetsAssistLogArchive,
 LetsAssistCursorProtocol, LetsAssistVideoProtocol, MacFileCredential,
 MacDeviceIdentity, MacSessionTransport;
type
 TPeer=class(TObject,ILetsAssistSessionObserver)
  Transport:TMacSessionTransport;
  Wake:TMacTransportPump;
  Session:TSessionController;
  Logger:TFileLogger;
  Archive:TSessionDiagnostics;
  Root,Source:string;
  Owner:TThreadID;
  SenderRole:Boolean;
  Stops,Packets:Integer;
  constructor Create(const Dir:string;IsSender:Boolean;Credential:TMacFileCredential;Crypto:TOpaqueCryptoLibrary);
  destructor Destroy;override;
  procedure StopDesktop;
  procedure SessionStateChanged(State:TSessionState;const Detail:string);
  procedure SessionMessage(Kind:TMessageType;const Detail:string);
  procedure SessionClipboardTextReceived(const Text:UTF8String);
  procedure SessionLogLinesReceived(const Text:UTF8String);
  procedure SessionRemoteCursorStateReceived(const State:TRemoteCursorState);
  procedure SessionVideoReceiverFeedbackReceived(const Feedback:TVideoReceiverFeedback);
  procedure SessionVideoSenderActivityReceived(const Activity:TVideoSenderActivity);
 end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
constructor TPeer.Create(const Dir:string;IsSender:Boolean;Credential:TMacFileCredential;Crypto:TOpaqueCryptoLibrary);
begin
 inherited Create;Root:=Dir;ForceDirectories(Root);SenderRole:=IsSender;Owner:=GetCurrentThreadID;
 Logger:=TFileLogger.Create(Root+'/application.log');
 Transport:=TMacSessionTransport.Create(Logger,ParamStr(1)+'/libmsquic.dylib',Credential,True);
 Wake:=TMacTransportPump.Create(Transport);
 Session:=TSessionController.Create(Transport,Logger,'fixture',Crypto,nil,nil,Transport);
 Archive:=TSessionDiagnostics.Create(Session,Logger,Root+'/archive',Root,@StopDesktop);
 Session.SetObserver(Self);
end;
destructor TPeer.Destroy;
begin Wake.Free;Session.SetObserver(nil);Archive.Free;Session.Free;Transport.Free;Logger.Free;inherited Destroy;end;
procedure TPeer.StopDesktop;
begin Inc(Stops);Logger.Log(llInfo,'Synthetic desktop stopped');end;
procedure TPeer.SessionStateChanged(State:TSessionState;const Detail:string);
begin
 Check(GetCurrentThreadID=Owner,'Diagnostic state escaped owner thread');
 if State in [ssConnecting,ssNegotiating] then begin Logger.BeginSession(Root);Source:=Logger.FileName;end;
 if State=ssReady then Archive.Start(SenderRole);
 if State in [ssIdle,ssFailed] then begin Archive.Finalize;Logger.EndSession;end;
end;
procedure TPeer.SessionMessage(Kind:TMessageType;const Detail:string);begin end;
procedure TPeer.SessionClipboardTextReceived(const Text:UTF8String);begin end;
procedure TPeer.SessionRemoteCursorStateReceived(const State:TRemoteCursorState);begin end;
procedure TPeer.SessionVideoReceiverFeedbackReceived(const Feedback:TVideoReceiverFeedback);begin end;
procedure TPeer.SessionVideoSenderActivityReceived(const Activity:TVideoSenderActivity);begin end;
procedure TPeer.SessionLogLinesReceived(const Text:UTF8String);
begin Check(GetCurrentThreadID=Owner,'Diagnostic packet escaped owner thread');Inc(Packets);Archive.Receive(Text);end;
var A,B:TPeer;Crypto:TOpaqueCryptoLibrary;Credential:TMacFileCredential;
 Deadline:QWord;Password,Exported:string;Pass,I:Integer;Size:Int64;Sent:Boolean;
procedure Pump;
begin Application.ProcessMessages;A.Archive.Tick;B.Archive.Tick;Sleep(1);end;
procedure ConnectPeers;
begin
 A.Stops:=0;B.Stops:=0;A.Packets:=0;B.Packets:=0;
 Password:=Crypto.GenerateTemporaryPassword;
 A.Session.Listen(StrToInt(ParamStr(3)),Password);
 B.Session.Connect('127.0.0.1',StrToInt(ParamStr(3)));
 Deadline:=GetTickCount64+15000;
 repeat
  Pump;
  if B.Session.AwaitingTemporaryPassword then B.Session.SupplyTemporaryPassword(Password);
  if A.Session.CanGrantConsent then A.Session.GrantConsent;
 until ((A.Session.State=ssReady) and (B.Session.State=ssReady)) or (GetTickCount64>Deadline);
 Check((A.Session.State=ssReady) and (B.Session.State=ssReady),'Authentication did not complete');
end;
begin
 try
  Check(ParamCount=3,'Expected libraries, isolated fixture directory and port');
  Application.Initialize;
  Crypto:=TOpaqueCryptoLibrary.Create(ParamStr(1)+'/libletsassist_crypto.dylib');
  Credential:=EnsureMacDeviceIdentity(ParamStr(2),Crypto);
  A:=TPeer.Create(ParamStr(2)+'/assisted',True,Credential,Crypto);
  B:=TPeer.Create(ParamStr(2)+'/assistant',False,nil,Crypto);
  try
   Check(not A.Session.SendLogLines('@LA1|C'),'Unauthenticated archive sent');
   ConnectPeers;
   Check(not A.Archive.Active and not B.Archive.Active,'Opt-out started diagnostic archive');
   Check(not A.Session.SendLogLines('@LA1|C'),'Receiver opt-out bypassed');
   A.Transport.Stop;A.Transport.Pump;B.Transport.Stop;B.Transport.Pump;
   A.Session.DiagnosticLogSharingEnabled:=True;
   for Pass:=1 to 3 do begin
    ConnectPeers;
    Check(A.Archive.Active and B.Archive.Active,'Opt-in archive did not start');
    for I:=1 to 200 do A.Logger.Log(llInfo,'Synthetic Unicode: àèìòù — 日本語 '+IntToStr(I));
    if Pass=3 then begin
     // Interrupted stream retains both originals; the next session must start fresh.
     for I:=1 to 100 do Pump;
     A.Transport.Stop;A.Transport.Pump;B.Transport.Stop;B.Transport.Pump;
     Check(FileExists(A.Source) and not A.Archive.Active and not B.Archive.Active,'Abrupt close lost original or archive stayed active');
     Continue;
    end;
    if Pass=1 then Check(B.Archive.BeginClose,'Assistant close refused')
    else Check(A.Archive.BeginClose,'Assisted application close refused');
    Deadline:=GetTickCount64+20000;
    repeat Pump;until ((A.Session.State=ssIdle) and (B.Session.State=ssIdle)) or (GetTickCount64>Deadline);
    Check((A.Session.State=ssIdle) and (B.Session.State=ssIdle),'Diagnostic drain did not disconnect');
    Check((A.Stops=1) and (B.Stops=1),'Desktop stop was skipped or repeated');
    Check((A.Packets>0) and (B.Packets>0),'Archive packets missing');
    Exported:=B.Root+'/'+ChangeFileExt(ExtractFileName(A.Source),'')+'-assisted.log';
    Check(FileExists(Exported),'Verified assisted log not exported');
    Size:=ArchiveFileSize(Exported);
    Check(Size>10000,'Export missed fixture lines');
    Check(ArchiveHash(Exported,Size)=ArchiveHash(A.Source,Size),'Export differs from original prefix');
    Check(FileExists(A.Source),'Assisted original removed');
   end;
   // Reconnect after abrupt cancellation, including a stale archive inbox.
   ConnectPeers;Check(A.Archive.Active and B.Archive.Active,'Reconnect retained previous archive');
   { Ready does not imply that a fresh control stream has completed opening.
     Production archive delivery already retries transport backpressure. }
   Deadline:=GetTickCount64+2000;
   repeat
    Sent:=A.Session.SendLogLines('@LA1|invalid');
    if not Sent then Pump;
   until Sent or (GetTickCount64>Deadline);
   Check(Sent,'Malformed fixture was not sent');
   Deadline:=GetTickCount64+2000;
   repeat Pump;until not B.Archive.Active or (GetTickCount64>Deadline);
   Check(not B.Archive.Active and (B.Session.State=ssReady),'Malformed diagnostic killed desktop or stayed active');
   A.Transport.Stop;A.Transport.Pump;B.Transport.Stop;B.Transport.Pump;
   ConnectPeers;
   Check(B.Archive.BeginClose,'Stalled drain refused');
   Deadline:=GetTickCount64+8000;
   // The assisted peer stops dispatching packets: the collector must stop waiting.
   FreeAndNil(A.Wake);
   repeat B.Transport.Pump;B.Archive.Tick;Sleep(1);
   until (B.Session.State=ssIdle) or (GetTickCount64>Deadline);
   Check(B.Session.State=ssIdle,'Stalled diagnostic drain exceeded deadline');
   A.Transport.Stop;A.Transport.Pump;B.Transport.Stop;B.Transport.Pump;
   WriteLn('PASS native diagnostics: OPAQUE, opt-out/default, owner thread, compressed archives, Unicode SHA256, close from both peers, interruption, reconnect, malformed packet isolation and stalled drain deadline');
  finally B.Free;A.Free;Credential.Free;Crypto.Free;end;
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
