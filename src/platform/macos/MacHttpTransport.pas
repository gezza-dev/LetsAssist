unit MacHttpTransport;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, LetsAssistHttpIntf, LetsAssistRendezvousIntf;
type
  { Blocking worker-thread API. Cancel is safe from another thread. Foundation
    owns TLS verification and system proxy selection; no credential fallback. }
  TMacHttpTransport=class(TInterfacedObject,IRendezvousTransport,IHttpClient)
  private
    FLock:TRTLCriticalSection;
    FHandles:TFPList;
    FCancelled:Boolean;
    FError:string;
    FDirect:Boolean;
    FLimit,FTimeout:Cardinal;
    function BeginRequest(const URL,Method,Headers:string;const Body:UTF8String;WS:Boolean):Pointer;
    procedure ReleaseRequest(H:Pointer);
    procedure SetError(const S:string);
    function WaitForRequest(H:Pointer;out Status:LongInt):Boolean;
  public
    constructor Create(const LibraryPath:string;Direct:Boolean=False;
      MaxResponse:Cardinal=1048576;TimeoutMilliseconds:Cardinal=15000);
    destructor Destroy;override;
    function Send(const AMethod,AUrl,AHeaders:string;const ABody:UTF8String;out AResponse:UTF8String):Integer;
    function Post(const AUrl:string;out AResponse:UTF8String):Integer;
    function OpenSocket(const AUrl:string):IRendezvousSocket;
    procedure Cancel;
    function LastError:string;
  end;
implementation
uses Dynlibs;
var
  NativeLock:TRTLCriticalSection;
  NativeLibrary:TLibHandle=NilHandle;
  Start:function(URL,Method,Headers:PChar;Body:Pointer;Length:Cardinal;WS:LongInt;
    Timeout,Limit:Cardinal;Direct:LongInt):Pointer;cdecl;
  Poll:function(H:Pointer;Status:PLongInt):LongInt;cdecl;
  CopyData:function(H,Buffer:Pointer;Capacity:Cardinal;Error:LongInt):LongInt;cdecl;
  AbortRequest,FreeRequest,CloseSocket:procedure(H:Pointer);cdecl;
  Receive:function(H,Buffer:Pointer;Capacity,Timeout:Cardinal):LongInt;cdecl;
  SendMessage:function(H:Pointer;Text:PChar;Length,Timeout:Cardinal):LongInt;cdecl;
procedure LoadNative(const Path:string);
var ABI:function:LongInt;cdecl;
  function Symbol(const Name:string):Pointer;
  begin Result:=GetProcedureAddress(NativeLibrary,Name);
    if Result=nil then raise Exception.Create('Missing HTTP ABI symbol: '+Name); end;
begin
  EnterCriticalSection(NativeLock);
  try
    if NativeLibrary<>NilHandle then Exit;
    NativeLibrary:=LoadLibrary(Path);
    if NativeLibrary=NilHandle then raise Exception.Create('Cannot load macOS HTTP runtime');
    try
      Pointer(ABI):=Symbol('la_http_abi');
      if ABI()<>1 then raise Exception.Create('Unsupported macOS HTTP ABI');
      Pointer(Start):=Symbol('la_http_start'); Pointer(Poll):=Symbol('la_http_poll');
      Pointer(CopyData):=Symbol('la_http_copy'); Pointer(AbortRequest):=Symbol('la_http_abort');
      Pointer(FreeRequest):=Symbol('la_http_free'); Pointer(CloseSocket):=Symbol('la_ws_close');
      Pointer(Receive):=Symbol('la_ws_receive'); Pointer(SendMessage):=Symbol('la_ws_send');
    except UnloadLibrary(NativeLibrary); NativeLibrary:=NilHandle; raise; end;
  finally LeaveCriticalSection(NativeLock); end;
end;
function NativeError(H:Pointer):string;
var N:LongInt;
begin
  N:=CopyData(H,nil,0,1);
  if (N<0) or (N>4096) then Exit('Invalid native error');
  SetLength(Result,N);
  if N>0 then CopyData(H,@Result[1],N,1);
end;
type
  TMacHttpSocket=class(TInterfacedObject,IRendezvousSocket)
  private
    FOwner:TMacHttpTransport;
    FOwnerRef:IRendezvousTransport;
    FHandle:Pointer;
  public
    constructor Create(Owner:TMacHttpTransport;H:Pointer);
    destructor Destroy;override;
    procedure SendText(const AText:UTF8String);
    function ReceiveText(ATimeoutMilliseconds:Cardinal;out AText:UTF8String):TRendezvousReceive;
    procedure Close;
    procedure Abort;
    function LastError:string;
  end;
constructor TMacHttpSocket.Create(Owner:TMacHttpTransport;H:Pointer);
begin inherited Create;FOwner:=Owner;FOwnerRef:=Owner;FHandle:=H;end;
destructor TMacHttpSocket.Destroy;
begin FOwner.ReleaseRequest(FHandle);FOwnerRef:=nil;inherited Destroy;end;
procedure TMacHttpSocket.SendText(const AText:UTF8String);
begin SendMessage(FHandle,PChar(AText),Length(AText),FOwner.FTimeout);end;
function TMacHttpSocket.ReceiveText(ATimeoutMilliseconds:Cardinal;out AText:UTF8String):TRendezvousReceive;
var N:LongInt;
begin
  SetLength(AText,FOwner.FLimit);
  N:=Receive(FHandle,@AText[1],Length(AText),ATimeoutMilliseconds);
  if N>=0 then begin SetLength(AText,N);Exit(rrMessage);end;
  AText:='';if N=-1 then Result:=rrTimeout else Result:=rrClosed;
end;
procedure TMacHttpSocket.Close;
begin CloseSocket(FHandle);end;
procedure TMacHttpSocket.Abort;
begin AbortRequest(FHandle);end;
function TMacHttpSocket.LastError:string;
begin Result:=NativeError(FHandle);end;
constructor TMacHttpTransport.Create(const LibraryPath:string;Direct:Boolean;MaxResponse:Cardinal;TimeoutMilliseconds:Cardinal);
begin
  inherited Create;InitCriticalSection(FLock);FHandles:=TFPList.Create;
  if (MaxResponse=0) or (MaxResponse>16*1024*1024) or (TimeoutMilliseconds=0) then
    raise Exception.Create('Invalid HTTP transport limits');
  FDirect:=Direct;FLimit:=MaxResponse;FTimeout:=TimeoutMilliseconds;LoadNative(LibraryPath);
end;
destructor TMacHttpTransport.Destroy;
begin Cancel;FHandles.Free;DoneCriticalSection(FLock);inherited Destroy;end;
procedure TMacHttpTransport.SetError(const S:string);
begin EnterCriticalSection(FLock);try FError:=S;finally LeaveCriticalSection(FLock);end;end;
function TMacHttpTransport.LastError:string;
begin EnterCriticalSection(FLock);try Result:=FError;finally LeaveCriticalSection(FLock);end;end;
function TMacHttpTransport.BeginRequest(const URL,Method,Headers:string;const Body:UTF8String;WS:Boolean):Pointer;
begin
  EnterCriticalSection(FLock);
  try
    Result:=nil;
    if FCancelled then begin FError:='Transport cancelled';Exit;end;
    FError:='';
    if (Pos(#0,URL)>0) or (Pos(#0,Method)>0) or (Pos(#0,Headers)>0) then begin
      FError:='Invalid null byte in request metadata';Exit;
    end;
    if Length(Body)>FLimit then begin FError:='HTTP request exceeds limit';Exit;end;
    Result:=Start(PChar(URL),PChar(Method),PChar(Headers),PChar(Body),Length(Body),Ord(WS),FTimeout,FLimit,Ord(FDirect));
    if Result<>nil then FHandles.Add(Result) else FError:='Cannot create network request';
  finally LeaveCriticalSection(FLock);end;
end;
procedure TMacHttpTransport.ReleaseRequest(H:Pointer);
begin
  if H=nil then Exit;
  EnterCriticalSection(FLock);
  try FHandles.Remove(H);FreeRequest(H);finally LeaveCriticalSection(FLock);end;
end;
function TMacHttpTransport.WaitForRequest(H:Pointer;out Status:LongInt):Boolean;
var Deadline:QWord;State:LongInt;
begin
  Deadline:=GetTickCount64+FTimeout;Result:=False;
  repeat
    State:=Poll(H,@Status);
    if State<>0 then Break;
    if GetTickCount64>=Deadline then begin AbortRequest(H);SetError('Network request timed out');Exit;end;
    Sleep(5);
  until False;
  Result:=State=1;
  if not Result then SetError(NativeError(H));
end;
function TMacHttpTransport.Send(const AMethod,AUrl,AHeaders:string;const ABody:UTF8String;out AResponse:UTF8String):Integer;
var H:Pointer;N,Status:LongInt;
begin
  Result:=0;AResponse:='';H:=BeginRequest(AUrl,AMethod,AHeaders,ABody,False);if H=nil then Exit;
  try
    if not WaitForRequest(H,Status) then Exit;
    N:=CopyData(H,nil,0,0);
    if (N<0) or (N>LongInt(FLimit)) then begin SetError('HTTP response exceeds limit');Exit;end;
    SetLength(AResponse,N);if N>0 then CopyData(H,@AResponse[1],N,0);Result:=Status;
  finally ReleaseRequest(H);end;
end;
function TMacHttpTransport.Post(const AUrl:string;out AResponse:UTF8String):Integer;
begin Result:=Send('POST',AUrl,'','',AResponse);end;
function TMacHttpTransport.OpenSocket(const AUrl:string):IRendezvousSocket;
var URL:string;H:Pointer;Status:LongInt;
begin
  Result:=nil;URL:=AUrl;
  if LowerCase(Copy(URL,1,8))='https://' then URL:='wss://'+Copy(URL,9,MaxInt)
  else if LowerCase(Copy(URL,1,7))='http://' then URL:='ws://'+Copy(URL,8,MaxInt);
  H:=BeginRequest(URL,'GET','','',True);if H=nil then Exit;
  if WaitForRequest(H,Status) then begin
    try Result:=TMacHttpSocket.Create(Self,H);except ReleaseRequest(H);raise;end;
  end else ReleaseRequest(H);
end;
procedure TMacHttpTransport.Cancel;
var I:Integer;
begin
  EnterCriticalSection(FLock);
  try FCancelled:=True;if Assigned(FHandles) then for I:=0 to FHandles.Count-1 do AbortRequest(FHandles[I]);
  finally LeaveCriticalSection(FLock);end;
end;
initialization InitCriticalSection(NativeLock);
finalization
  { Foundation may still deliver asynchronous invalidation callbacks. Keep its
    Objective-C classes/code mapped until process exit instead of dlclose. }
  DoneCriticalSection(NativeLock);
end.
