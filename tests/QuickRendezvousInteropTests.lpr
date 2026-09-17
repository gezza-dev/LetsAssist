program QuickRendezvousInteropTests;
{$mode objfpc}{$H+}
uses SysUtils,Dynlibs,Windows,fpjson,jsonparser,LetsAssistCrypto,
 LetsAssistDeviceSigner,LetsAssistRendezvousClient,LetsAssistRendezvousIntf,WindowsWinHttpTransport,
 LetsAssistQuickAnnouncement,WindowsQuickRendezvous,LetsAssistRendezvousRouter;
type TStart=function(P:PChar):PChar;cdecl;TStop=procedure(H:QWord);cdecl;TFree=procedure(P:PChar);cdecl;
 TUnavailable=class(TInterfacedObject,IRendezvousTransport)
  function Post(const U:string;out R:UTF8String):Integer;
  function OpenSocket(const U:string):IRendezvousSocket;
  procedure Cancel;function LastError:string;
 end;
function TUnavailable.Post(const U:string;out R:UTF8String):Integer;begin R:='';Result:=0;end;
function TUnavailable.OpenSocket(const U:string):IRendezvousSocket;begin Result:=nil;end;
procedure TUnavailable.Cancel;begin end;
function TUnavailable.LastError:string;begin Result:='ntfy unavailable fixture';end;
procedure Check(B:Boolean;const S:string);begin if not B then raise Exception.Create(S);end;
function RouterEvent(R:TRendezvousRouter;Kind:TRendezvousEventKind):TRendezvousEvent;
var Start:QWord;
begin
 Start:=GetTickCount64;
 repeat
  if R.NextEvent(Result) then begin Check(Result.Kind=Kind,'Unexpected routed event');Exit;end;
  Sleep(10);Check(GetTickCount64-Start<6000,'Real routed event timed out: '+R.RouteDescription);
 until False;
end;
procedure TestRealRouter(const Local:string;Owner,Assistant:IRendezvousSigner);
var R,A:TRendezvousRouter;Q,N:IRendezvousTransport;Scenario:Integer;E:TRendezvousEvent;
begin
 for Scenario:=0 to 1 do begin
  Sleep(100);
  if Scenario=0 then begin Q:=TWindowsWinHttpTransport.Create('router-test',True);N:=TUnavailable.Create;end
  else begin Q:=nil;N:=TWindowsWinHttpTransport.Create('router-test',True);end;
  R:=TRendezvousRouter.Create(Local,'123456789',rrReceiver,'',Q,N,Owner);
  if Scenario=0 then begin Q:=TWindowsWinHttpTransport.Create('router-test',True);N:=TUnavailable.Create;end
  else begin Q:=TUnavailable.Create;N:=TWindowsWinHttpTransport.Create('router-test',True);end;
  A:=TRendezvousRouter.Create(Local,'123456789',rrAssistant,'',Q,N,Assistant);
  try
   RouterEvent(R,rekSessionRequest);RouterEvent(A,rekPeerReady);
   R.SendEnvelope('challenge');E:=RouterEvent(A,rekEnvelope);Check(E.Payload='challenge','routed challenge changed');
   A.SendEnvelope('answer');E:=RouterEvent(R,rekEnvelope);Check(E.Payload='answer','routed answer changed');
  finally R.Cancel;A.Cancel;R.WaitFor;A.WaitFor;R.Free;A.Free;end;
 end;
 WriteLn('PASS real router: Direct pair and Direct-to-Named fallback, signed WinHTTP exchanges and shutdown.');
end;
procedure TestAnnouncements;
var J,Outer:TJSONObject;Records,Encrypted:string;
begin
 Check(ValidQuickURL('https://sample-test.trycloudflare.com'),'Valid tunnel URL rejected');
 Check(not ValidQuickURL('https://a.trycloudflare.com.evil.example'),'Suffix confusion accepted');
 Check(not ValidQuickURL('https://a.trycloudflare.com:443'),'Port accepted');
 Check(not ValidQuickURL('https://user@a.trycloudflare.com'),'Userinfo accepted');
 Check(not ValidQuickURL('http://a.trycloudflare.com'),'Plain HTTP accepted');
 Check(not ValidQuickURL('https://a.trycloudflare.com/path'),'Unexpected path accepted');
 J:=TJSONObject.Create;Outer:=TJSONObject.Create;
 try
  J.Add('version',1);J.Add('id','123456789');J.Add('url','https://sample-test.trycloudflare.com');J.Add('expires',1300);
  Outer.Add('event','message');Outer.Add('message',J.AsJSON);
  Check(FindQuickAnnouncement(Outer.AsJSON,'123456789',1000)='','Legacy plaintext accepted');
  Encrypted:=MakeQuickAnnouncement('123456789','https://sample-test.trycloudflare.com',1300);
  Check((Pos('123456789',Encrypted)=0) and (Pos('trycloudflare',Encrypted)=0) and (Pos('"id"',Encrypted)=0),'Public announcement leaks ID or URL');
  Outer.Strings['message']:=Encrypted;Records:=Outer.AsJSON;
  Check(FindQuickAnnouncement('invalid'+LineEnding+Records,'123456789',1000)<>'','Valid announcement missing');
  Check(FindQuickAnnouncement(Records,'123456789',1300)='','Expired announcement accepted');
  Check(FindQuickAnnouncement(Records,'987654321',1000)='','Wrong ID accepted');
  Check(FindQuickAnnouncement(Records,'123456789',900)='','Excess lifetime accepted');
 finally Outer.Free;J.Free;end;
end;
var Lib:TLibHandle;Start:TStart;Stop:TStop;FreeText:TFree;Handle:QWord;
 Crypto:TOpaqueCryptoLibrary;Secret,Pub:TBytes;Owner,Assistant:IRendezvousSigner;
 R,A:TRendezvousClient;J:TJSONObject;D:TJSONData;P:PChar;Local,Dir:string;E:TRendezvousEvent;
 Q:IRendezvousTransport;Response:UTF8String;
begin
 try
 TestAnnouncements;
 Dir:=ExtractFilePath(ParamStr(0));SetEnvironmentVariable('LETSASSIST_QUICK_FIXTURE','1');
 Lib:=Dynlibs.LoadLibrary(Dir+'LetsAssistNetBird.dll');Check(Lib<>NilHandle,'DLL missing');
 Start:=TStart(GetProcedureAddress(Lib,'la_quick_start'));Stop:=TStop(GetProcedureAddress(Lib,'la_quick_stop'));FreeText:=TFree(GetProcedureAddress(Lib,'la_netbird_string_free'));
 Crypto:=TOpaqueCryptoLibrary.Create(Dir+'letsassist_crypto.dll');
 try
  Crypto.GenerateSigningKey(Secret,Pub);Owner:=TLetsAssistDeviceSigner.Create(Crypto,Secret);
  Crypto.GenerateSigningKey(Secret,Pub);Assistant:=TLetsAssistDeviceSigner.Create(Crypto,Secret);
  Q:=TQuickRendezvousTransport.Create(rrAssistant,'123456789',Assistant.DeviceKey);
  Check(Q.Post('https://example.invalid/identity',Response)=0,'Central identity request was not refused');
  Q.Cancel;Check(Q.OpenSocket('https://example.invalid')=nil,'Cancelled discovery was attempted');Q:=nil;
  J:=TJSONObject.Create;
  try J.Add('ID','123456789');J.Add('Owner',Owner.DeviceKey);J.Add('Executable',Dir+'QuickRendezvousFixture.exe');P:=Start(PChar(J.AsJSON));finally J.Free;end;
  try D:=GetJSON(StrPas(P));finally FreeText(P);end;
  try Check(TJSONObject(D).Get('error','')='',D.AsJSON);Handle:=TJSONObject(D).Get('id',Int64(0));Local:=TJSONObject(D).Get('local','');finally D.Free;end;
  try
   WriteLn('Local server ready');Flush(Output);
   R:=TRendezvousClient.Create(Local,TWindowsWinHttpTransport.Create('Quick-test',True),Owner);
   A:=TRendezvousClient.Create(Local,TWindowsWinHttpTransport.Create('Quick-test',True),Assistant);
   try
    WriteLn('Opening receiver');Flush(Output);
    Check(R.OpenSession('123456789',rrReceiver,''),'Receiver open');Check(R.Poll(3000).Kind=rekRegistered,'Receiver registration');
    WriteLn('Receiver registered');Flush(Output);
    Check(A.OpenSession('123456789',rrAssistant,''),'Assistant open');Check(A.Poll(3000).Kind=rekRegistered,'Assistant registration');
    Check(R.Poll(3000).Kind=rekSessionRequest,'Session request');Check(A.Poll(3000).Kind=rekPeerReady,'Peer ready');
    Check(A.SendEnvelope('interop'),'Send envelope');E:=R.Poll(3000);Check((E.Kind=rekEnvelope) and (E.Payload='interop'),'Envelope relay');
    Check(R.Poll(50).Kind=rekQuiet,'Idle poll');
   finally WriteLn('Closing clients');Flush(Output);A.CancelReceive;R.CancelReceive;A.Free;R.Free;end;
   TestRealRouter(Local,Owner,Assistant);
  finally Stop(Handle);end;
  Owner:=nil;Assistant:=nil;
 finally Crypto.Free;end;
 WriteLn('PASS: Pascal/WinHTTP -> Go signed introduction, relay, idle poll and shutdown; no external network.');
 except on E:Exception do begin WriteLn('FAIL: ',E.Message);Halt(1);end;end;
end.
