unit WindowsQuickRendezvous;
{$mode objfpc}{$H+}
interface
uses SysUtils,Classes,LetsAssistRendezvousIntf,LetsAssistRendezvousClient,LetsAssistHttpIntf;
type
 TQuickRendezvousTransport=class(TInterfacedObject,IRendezvousTransport)
 private
  FRole:TRendezvousRole;FID,FOwner,FLocal,FPublic,FTopic,FFailure:string;
  FHandle:QWord;FCancelled:LongInt;FLastPublish:QWord;
  FInner,FPublisher:IRendezvousTransport;FHTTP:IHttpClient;
  procedure Publish;
  function Cancelled:Boolean;
 public
  constructor Create(Role:TRendezvousRole;const ID,Owner:string);
  destructor Destroy;override;
  function Post(const URL:string;out Response:UTF8String):Integer;
  function OpenSocket(const URL:string):IRendezvousSocket;
  procedure Cancel;
  function LastError:string;
 end;
implementation
uses Dynlibs,fpjson,jsonparser,DateUtils,Windows,WindowsWinHttpTransport,LetsAssistProxy,LetsAssistQuickAnnouncement;
type
 TStart=function(P:PChar):PChar;cdecl;
 TStatus=function(ID:QWord):PChar;cdecl;
 TStop=procedure(ID:QWord);cdecl;
 TFree=procedure(P:PChar);cdecl;
 TQuickSocket=class(TInterfacedObject,IRendezvousSocket)
 private FSocket:IRendezvousSocket;FOwner:TQuickRendezvousTransport;FKeepAlive:IRendezvousTransport;
 public
  constructor Create(S:IRendezvousSocket;Owner:TQuickRendezvousTransport);
  procedure SendText(const Text:UTF8String);
  function ReceiveText(Timeout:Cardinal;out Text:UTF8String):TRendezvousReceive;
  procedure Close;procedure Abort;function LastError:string;
 end;
var StartQuick:TStart;StatusQuick:TStatus;StopQuick:TStop;TopicQuick:TStart;FreeString:TFree;
function Take(P:PChar):string;
begin
 if P=nil then raise Exception.Create('Quick Tunnel returned no result');
 try Result:=StrPas(P);finally FreeString(P);end;
end;
constructor TQuickRendezvousTransport.Create(Role:TRendezvousRole;const ID,Owner:string);
var Lib:TLibHandle;
begin
 inherited Create;FRole:=Role;FID:=DigitsOnly(ID);FOwner:=Owner;
 if (Role=rrReceiver) and ProxyConfigured then raise Exception.Create('Experimental Quick Tunnel hosting requires Direct connection; proxy tunneling is not supported yet');
 Lib:=Windows.GetModuleHandle('LetsAssistNetBird.dll');
 if Lib=NilHandle then Lib:=Dynlibs.LoadLibrary(ExtractFilePath(ParamStr(0))+'LetsAssistNetBird.dll');
 if Lib=NilHandle then raise Exception.Create('Quick Tunnel library is missing');
 StartQuick:=TStart(GetProcedureAddress(Lib,'la_quick_start'));StatusQuick:=TStatus(GetProcedureAddress(Lib,'la_quick_status'));
 StopQuick:=TStop(GetProcedureAddress(Lib,'la_quick_stop'));TopicQuick:=TStart(GetProcedureAddress(Lib,'la_quick_topic'));
 FreeString:=TFree(GetProcedureAddress(Lib,'la_netbird_string_free'));
 if not Assigned(StartQuick) or not Assigned(StatusQuick) or not Assigned(StopQuick) or not Assigned(TopicQuick) or not Assigned(FreeString) then raise Exception.Create('Update the Quick Tunnel library');
 FTopic:=Take(TopicQuick(PChar(FID)));
 FPublisher:=TWindowsWinHttpTransport.Create('LetsAssist-Quick-Rendezvous',False,262144);FHTTP:=FPublisher as IHttpClient;
 FInner:=TWindowsWinHttpTransport.Create('LetsAssist-Quick-Session',Role=rrReceiver);
end;
destructor TQuickRendezvousTransport.Destroy;
begin
 Cancel;if FHandle<>0 then StopQuick(FHandle);FHandle:=0;inherited Destroy;
end;
function TQuickRendezvousTransport.Cancelled:Boolean;
begin Result:=InterlockedCompareExchange(FCancelled,0,0)<>0;end;
procedure TQuickRendezvousTransport.Cancel;
begin InterlockedExchange(FCancelled,1);if Assigned(FInner) then FInner.Cancel;if Assigned(FPublisher) then FPublisher.Cancel;end;
function TQuickRendezvousTransport.LastError:string;
begin Result:=FFailure;end;
function TQuickRendezvousTransport.Post(const URL:string;out Response:UTF8String):Integer;
begin Response:='';FFailure:='Quick Tunnel does not allocate central identities';Result:=0;end;
procedure TQuickRendezvousTransport.Publish;
var Message,Response:UTF8String;Code:Integer;
begin
 if Cancelled or (FRole<>rrReceiver) or (FPublic='') then Exit;
  Message:=MakeQuickAnnouncement(FID,FPublic,DateTimeToUnix(LocalTimeToUniversal(Now))+300);
  Code:=FHTTP.Send('POST','https://ntfy.sh/'+FTopic,'Content-Type: text/plain'#13#10'Firebase: no',Message,Response);
  FLastPublish:=GetTickCount64;
  if Code<>200 then raise Exception.CreateFmt('ntfy announcement failed (HTTP %d)',[Code]);
end;
function TQuickRendezvousTransport.OpenSocket(const URL:string):IRendezvousSocket;
var J:TJSONData;Args:TJSONObject;Start:QWord;Response:UTF8String;Code:Integer;Socket:IRendezvousSocket;
begin
 Result:=nil;if Cancelled then Exit;FFailure:='';
 try
 if FRole=rrReceiver then begin
  if FHandle=0 then begin
   Args:=TJSONObject.Create;
   try Args.Add('ID',FID);Args.Add('Owner',FOwner);Args.Add('Executable',ExtractFilePath(ParamStr(0))+'cloudflared.exe');
    J:=GetJSON(Take(StartQuick(PChar(Args.AsJSON))));
   finally Args.Free;end;
   try
    FFailure:=TJSONObject(J).Get('error','');if FFailure<>'' then Exit;
    FHandle:=TJSONObject(J).Get('id',Int64(0));FLocal:=TJSONObject(J).Get('local','');
    if (FHandle=0) or (Copy(FLocal,1,17)<>'http://127.0.0.1:') then raise Exception.Create('Invalid local rendezvous');
   finally J.Free;end;
  end;
  Start:=GetTickCount64;
  repeat
   if Cancelled then Exit;
   J:=GetJSON(Take(StatusQuick(FHandle)));
   try FFailure:=TJSONObject(J).Get('error','');FPublic:=TJSONObject(J).Get('url','');finally J.Free;end;
   if FFailure<>'' then begin StopQuick(FHandle);FHandle:=0;Exit;end;
   if ValidQuickURL(FPublic) then Break;
   if GetTickCount64-Start>65000 then raise Exception.Create('Quick Tunnel startup timed out');Sleep(100);
  until False;
  Publish;if Cancelled then Exit;
  Socket:=FInner.OpenSocket(FLocal+'/session?id='+FID);
 end else begin
  Code:=FHTTP.Send('GET','https://ntfy.sh/'+FTopic+'/json?poll=1&since=5m','', '',Response);
  if Code<>200 then raise Exception.CreateFmt('ntfy lookup failed (HTTP %d)',[Code]);
  FPublic:=FindQuickAnnouncement(Response,FID,DateTimeToUnix(LocalTimeToUniversal(Now)));
  if FPublic='' then raise Exception.Create('No current Quick Tunnel announcement for this ID');
  if Cancelled then Exit;Socket:=FInner.OpenSocket(FPublic+'/session?id='+FID);
 end;
 if Socket=nil then begin FFailure:=FInner.LastError;Exit;end;
 Result:=TQuickSocket.Create(Socket,Self);
 except on E:Exception do FFailure:=E.Message;end;
end;
constructor TQuickSocket.Create(S:IRendezvousSocket;Owner:TQuickRendezvousTransport);
begin inherited Create;FSocket:=S;FOwner:=Owner;FKeepAlive:=Owner;end;
procedure TQuickSocket.SendText(const Text:UTF8String);begin FSocket.SendText(Text);end;
function TQuickSocket.ReceiveText(Timeout:Cardinal;out Text:UTF8String):TRendezvousReceive;
begin
 if (FOwner.FRole=rrReceiver) and not FOwner.Cancelled and (GetTickCount64-FOwner.FLastPublish>120000) then
  try FOwner.Publish;except on E:Exception do FOwner.FFailure:=E.Message;end;
 Result:=FSocket.ReceiveText(Timeout,Text);
end;
// A temporary rendezvous has no durable state to flush. Abort also avoids
// waiting for a Cloudflare closing handshake during reconnection/teardown.
procedure TQuickSocket.Close;begin FSocket.Abort;end;
procedure TQuickSocket.Abort;begin FSocket.Abort;end;
function TQuickSocket.LastError:string;begin Result:=FSocket.LastError;end;
end.
