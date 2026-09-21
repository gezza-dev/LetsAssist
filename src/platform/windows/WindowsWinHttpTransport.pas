unit WindowsWinHttpTransport;

{$mode objfpc}{$H+}

interface

uses
  Classes, WindowsProxyAdapter,
  LetsAssistHttpIntf,
  LetsAssistRendezvousIntf,
  SysUtils;

{ The rendezvous transport on Windows, on top of WinHTTP.

  WinHTTP has spoken WebSocket since Windows 8, and using it rather than
  writing RFC 6455 by hand is not only less code. It brings TLS with the
  system's own certificate store and policies, and it brings proxy discovery -
  and an assisted machine is exactly the kind of machine that sits behind a
  corporate proxy nobody remembers configuring. A hand-rolled socket would
  have to be told about all of that, and would be told wrong.

  The calls here are synchronous. WinHTTP's asynchronous mode exists, but the
  session socket is driven from a thread of its own that has nothing else to
  do, and a blocking read with a deadline is far easier to reason about than a
  callback that can arrive during teardown. }

type
  EWinHttpTransport = class(Exception);

  { One WinHTTP session serves both jobs: the rendezvous, which needs a bare
    POST and a WebSocket, and the NetBird API, which needs methods, headers
    and bodies. They share the certificate store and the discovered proxy
    because they share the session. }
  TWindowsWinHttpTransport = class(TInterfacedObject, IRendezvousTransport,
    IHttpClient)
  private
    FLastError: string;
    FSession: Pointer;
    FAdapter:IWindowsProxyAdapter;
    FUserAgent: WideString;
    FPACURL, FStaticProxy, FCredentialScope: string;
    FProxyUser, FProxyPassword: WideString;
    FCancelled: LongInt;
    FMaxResponse:Integer;
    FTimeoutMilliseconds:Integer;
    function ConfigureRequest(Request: Pointer; const URL: string): Boolean;
    function Cancelled: Boolean;
    procedure Fail(const AWhat: string);
  public
    constructor Create(const AUserAgent: string; ALocalOnly:Boolean=False; AMaxResponse:Integer=0;
      ATimeoutMilliseconds:Integer=15000);
    destructor Destroy; override;
    function Send(const AMethod, AUrl, AHeaders: string;
      const ABody: UTF8String; out AResponse: UTF8String): Integer;
    function Post(const AUrl: string; out AResponse: UTF8String): Integer;
    function OpenSocket(const AUrl: string): IRendezvousSocket;
    procedure Cancel;
    function LastError: string;
  end;

implementation

uses
  Windows, LetsAssistProxy, WindowsPACResolver, LetsAssistProxyCredentials;

const
  WINHTTP = 'winhttp.dll';

  WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY = 4;
  WINHTTP_FLAG_SECURE = $00800000;
  WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET = 114;
  WINHTTP_OPTION_RECEIVE_TIMEOUT = 6;
  INTERNET_DEFAULT_HTTPS_PORT = 443;

  WINHTTP_WEB_SOCKET_BINARY_MESSAGE_BUFFER_TYPE = 0;
  WINHTTP_WEB_SOCKET_BINARY_FRAGMENT_BUFFER_TYPE = 1;
  WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE = 2;
  WINHTTP_WEB_SOCKET_UTF8_FRAGMENT_BUFFER_TYPE = 3;
  WINHTTP_WEB_SOCKET_CLOSE_BUFFER_TYPE = 4;

  WINHTTP_WEB_SOCKET_SUCCESS_CLOSE_STATUS = 1000;

  { How long teardown waits for the reader to end of its own accord before
    closing the handle underneath it. }
  READER_EXIT_TIMEOUT_MS = 2000;

  { Values taken from winhttp.h in the 10.0.26100.0 Windows SDK rather than
    from memory. }
  ERROR_WINHTTP_TIMEOUT = 12002;
  ERROR_WINHTTP_OPERATION_CANCELLED = 12017;
  ERROR_WINHTTP_CONNECTION_ERROR = 12030;

type
  TWinHttpBufferType = DWORD;

function WinHttpSetCredentials(Request: Pointer; Target, Scheme: DWORD;
  UserName, Password: PWideChar; Params: Pointer): BOOL; stdcall; external WINHTTP;
function WinHttpOpen(AUserAgent: PWideChar; AAccessType: DWORD;
  AProxy, AProxyBypass: PWideChar; AFlags: DWORD): Pointer; stdcall;
  external WINHTTP name 'WinHttpOpen';
function WinHttpConnect(ASession: Pointer; AServerName: PWideChar;
  AServerPort: Word; AReserved: DWORD): Pointer; stdcall;
  external WINHTTP name 'WinHttpConnect';
function WinHttpOpenRequest(AConnect: Pointer; AVerb, AObjectName,
  AVersion, AReferrer: PWideChar; AAcceptTypes: Pointer;
  AFlags: DWORD): Pointer; stdcall;
  external WINHTTP name 'WinHttpOpenRequest';
function WinHttpSetOption(AHandle: Pointer; AOption: DWORD; ABuffer: Pointer;
  ABufferLength: DWORD): BOOL; stdcall;
  external WINHTTP name 'WinHttpSetOption';
function WinHttpSetTimeouts(AHandle: Pointer; AResolve, AConnect, ASend,
  AReceive: Integer): BOOL; stdcall;
  external WINHTTP name 'WinHttpSetTimeouts';
function WinHttpSendRequest(ARequest: Pointer; AHeaders: PWideChar;
  AHeadersLength: DWORD; AOptional: Pointer; AOptionalLength: DWORD;
  ATotalLength: DWORD; AContext: PtrUInt): BOOL; stdcall;
  external WINHTTP name 'WinHttpSendRequest';
function WinHttpReceiveResponse(ARequest: Pointer;
  AReserved: Pointer): BOOL; stdcall;
  external WINHTTP name 'WinHttpReceiveResponse';
function WinHttpQueryHeaders(ARequest: Pointer; AInfoLevel: DWORD;
  AName: PWideChar; ABuffer: Pointer; ABufferLength: PDWORD;
  AIndex: PDWORD): BOOL; stdcall;
  external WINHTTP name 'WinHttpQueryHeaders';
function WinHttpReadData(ARequest: Pointer; ABuffer: Pointer;
  ABytesToRead: DWORD; ABytesRead: PDWORD): BOOL; stdcall;
  external WINHTTP name 'WinHttpReadData';
function WinHttpCloseHandle(AHandle: Pointer): BOOL; stdcall;
  external WINHTTP name 'WinHttpCloseHandle';
function WinHttpWebSocketCompleteUpgrade(ARequest: Pointer;
  AContext: PtrUInt): Pointer; stdcall;
  external WINHTTP name 'WinHttpWebSocketCompleteUpgrade';
function WinHttpWebSocketSend(ASocket: Pointer;
  ABufferType: TWinHttpBufferType; ABuffer: Pointer;
  ABufferLength: DWORD): DWORD; stdcall;
  external WINHTTP name 'WinHttpWebSocketSend';
function WinHttpWebSocketReceive(ASocket: Pointer; ABuffer: Pointer;
  ABufferLength: DWORD; ABytesRead: PDWORD;
  ABufferType: PDWORD): DWORD; stdcall;
  external WINHTTP name 'WinHttpWebSocketReceive';
function WinHttpWebSocketClose(ASocket: Pointer; AStatus: Word;
  AReason: Pointer; AReasonLength: DWORD): DWORD; stdcall;
  external WINHTTP name 'WinHttpWebSocketClose';

const
  WINHTTP_QUERY_STATUS_CODE = 19;
  WINHTTP_QUERY_FLAG_NUMBER = $20000000;

type
  TWinHttpWebSocket = class;

  { Reads the socket for as long as it is open.

    A synchronous WinHttpWebSocketReceive has no deadline: Microsoft documents
    no timeout for it, and documents exactly one way to interrupt one that is
    pending - calling WinHttpWebSocketClose from elsewhere, which makes it
    return ERROR_WINHTTP_OPERATION_CANCELLED. So the blocking read lives on a
    thread of its own and the caller waits on what it has delivered. An
    assisted machine spends nearly all its life in this wait. }
  TWinHttpSocketReader = class(TThread)
  private
    FOwner: TWinHttpWebSocket;
  protected
    procedure Execute; override;
  public
    constructor Create(AOwner: TWinHttpWebSocket);
  end;

  { One WebSocket, and the request handle it grew out of. WinHTTP keeps the
    request alive behind the socket, so both are closed here. }
  TWinHttpWebSocket = class(TInterfacedObject, IRendezvousSocket)
  private
    FArrived: PRTLEvent;
    FAdapter:IWindowsProxyAdapter;
    FClosing: Boolean;
    FConnect: Pointer;
    FEnded: Boolean;
    FLastError: string;
    FLock: TRTLCriticalSection;
    FPending: array of UTF8String;
    FReader: TWinHttpSocketReader;
    FRequest: Pointer;
    FSocket: Pointer;
    procedure Deliver(const AText: UTF8String);
    procedure ReaderFinished(const AFailure: string);
    function TakePending(out AText: UTF8String): Boolean;
  public
    constructor Create(AConnect, ARequest, ASocket: Pointer);
    destructor Destroy; override;
    procedure SendText(const AText: UTF8String);
    function ReceiveText(ATimeoutMilliseconds: Cardinal;
      out AText: UTF8String): TRendezvousReceive;
    procedure Close;
    procedure Abort;
    function LastError: string;
  end;

{ Splits an https or wss URL into the parts WinHTTP wants separately. }
function SplitUrl(const AUrl: string; out AHost: WideString;
  out APort: Word; out APath: WideString; out ASecure: Boolean): Boolean;
var
  Authority: string;
  PathStart: SizeInt;
  PortMark: SizeInt;
  Remainder: string;
begin
  Result := False;
  ASecure := True;
  if Copy(AUrl, 1, 6) = 'wss://' then
    Remainder := Copy(AUrl, 7, Length(AUrl))
  else if Copy(AUrl, 1, 8) = 'https://' then
    Remainder := Copy(AUrl, 9, Length(AUrl))
  else if Copy(AUrl, 1, 5) = 'ws://' then
  begin
    ASecure := False;
    Remainder := Copy(AUrl, 6, Length(AUrl));
  end
  else if Copy(AUrl, 1, 7) = 'http://' then
  begin
    ASecure := False;
    Remainder := Copy(AUrl, 8, Length(AUrl));
  end
  else
    Exit;

  PathStart := Pos('/', Remainder);
  if PathStart = 0 then
  begin
    Authority := Remainder;
    APath := '/';
  end
  else
  begin
    Authority := Copy(Remainder, 1, PathStart - 1);
    APath := WideString(Copy(Remainder, PathStart, Length(Remainder)));
  end;
  if Authority = '' then
    Exit;

  PortMark := Pos(':', Authority);
  if PortMark = 0 then
  begin
    AHost := WideString(Authority);
    if ASecure then
      APort := INTERNET_DEFAULT_HTTPS_PORT
    else
      APort := 80;
  end
  else
  begin
    AHost := WideString(Copy(Authority, 1, PortMark - 1));
    APort := Word(StrToIntDef(
      Copy(Authority, PortMark + 1, Length(Authority)), 0));
    if APort = 0 then
      Exit;
  end;
  Result := AHost <> '';
end;

constructor TWindowsWinHttpTransport.Create(const AUserAgent: string; ALocalOnly:Boolean; AMaxResponse:Integer; ATimeoutMilliseconds:Integer);
var ProxyName: WideString; UserName, Password: string;
begin
  inherited Create;
  if ATimeoutMilliseconds<1 then raise EWinHttpTransport.Create('Invalid HTTP timeout');
  FTimeoutMilliseconds:=ATimeoutMilliseconds;
  FMaxResponse:=AMaxResponse;
  FUserAgent := WideString(AUserAgent);
  { Automatic proxy discovery, because the machine that most needs this to
    work is the one whose owner cannot be asked what their proxy is. }
  FPACURL := SysUtils.GetEnvironmentVariable('LETSASSIST_PAC_URL');
  FStaticProxy:=SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY');
  FCredentialScope:=SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_CREDENTIAL_SCOPE');
  if ALocalOnly then begin FPACURL:='';FStaticProxy:='';FCredentialScope:='';UserName:='';Password:='';end
  else LoadRuntimeProxyCredentials(UserName,Password);
  FProxyUser:=UTF8Decode(UserName); FProxyPassword:=UTF8Decode(Password);
  ProxyName := UTF8Decode(ProxyAuthority(FStaticProxy));
  if (Pos('https://',LowerCase(FStaticProxy))=1) or (Pos('socks5://',LowerCase(FStaticProxy))=1) then begin
    FAdapter:=OpenWindowsProxyAdapter;
    ProxyName:=UTF8Decode(FAdapter.Authority);
    FProxyUser:='letsassist'; FProxyPassword:=UTF8Decode(FAdapter.Token);
  end;
  if ProxyName <> '' then
    FSession := WinHttpOpen(PWideChar(FUserAgent), 3 { NAMED_PROXY },
      PWideChar(ProxyName), nil, 0)
  else
  if ALocalOnly or (FPACURL<>'') or (SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_RESOLVED') = '1') then
    FSession := WinHttpOpen(PWideChar(FUserAgent), 1 { NO_PROXY }, nil, nil, 0)
  else
    FSession := WinHttpOpen(PWideChar(FUserAgent),
      WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, nil, nil, 0);
  if FSession = nil then
    raise EWinHttpTransport.CreateFmt('WinHTTP session failed: %s',
      [SysErrorMessage(GetLastError)]);
  WinHttpSetTimeouts(FSession,FTimeoutMilliseconds,FTimeoutMilliseconds,FTimeoutMilliseconds,FTimeoutMilliseconds);
  { WinHTTP also has a separate response-header deadline (default 90s). }
  if ATimeoutMilliseconds<15000 then
    WinHttpSetOption(FSession,7 {RECEIVE_RESPONSE_TIMEOUT},@FTimeoutMilliseconds,SizeOf(FTimeoutMilliseconds));
end;

function TWindowsWinHttpTransport.ConfigureRequest(Request:Pointer;const URL:string):Boolean;
{$push}{$packrecords c}
type TProxyInfo=record AccessType:DWORD;Proxy,Bypass:PWideChar;end;
{$pop}
var I:TProxyInfo;P:WideString;Policy:DWORD;SelectedProxy:string;
begin
 Result:=False;
 try
 SelectedProxy:=FStaticProxy;
 if FPACURL<>'' then SelectedProxy:=ResolvePACProxy(FSession,FPACURL,URL,FStaticProxy);
 if (FProxyUser<>'') and ((FCredentialScope='') or SameText(FCredentialScope,SelectedProxy)) then begin
   // PROXY target keeps credentials out of origin requests and TLS tunnels.
   if not WinHttpSetCredentials(Request,1 {PROXY},1 {BASIC},PWideChar(FProxyUser),PWideChar(FProxyPassword),nil) then begin Fail('Proxy credentials could not be applied');Exit;end;
 end;
 if FPACURL='' then Exit(True);
  P:=UTF8Decode(ProxyAuthority(SelectedProxy));
  if Cancelled then Exit;
  FillChar(I,SizeOf(I),0);I.AccessType:=1;
  if P<>'' then begin I.AccessType:=3;I.Proxy:=PWideChar(P);end;
  if not WinHttpSetOption(Request,38 {PROXY},@I,SizeOf(I)) then begin Fail('PAC request proxy failed');Exit;end;
  // A redirect cannot reuse routing chosen for another destination.
  // Return 3xx to the caller; current service endpoints need no redirects.
  Policy:=0;
  if not WinHttpSetOption(Request,88 {REDIRECT_POLICY},@Policy,SizeOf(Policy)) then begin Fail('PAC redirect policy failed');Exit;end;
  Result:=True;
 except on E:Exception do FLastError:=E.Message;end;
end;

destructor TWindowsWinHttpTransport.Destroy;
begin
  if FSession <> nil then
  begin
    WinHttpCloseHandle(FSession);
    FSession := nil;
  end;
  inherited Destroy;
end;

{ The number as well as the text. WinHTTP's own codes start at 12000 and are
  not system messages, so SysErrorMessage renders them as nothing at all - and
  a failure that reports an empty reason is a failure that has to be guessed
  at. }
procedure TWindowsWinHttpTransport.Fail(const AWhat: string);
var
  Code: DWORD;
begin
  Code := GetLastError;
  FLastError := Format('%s: %d %s', [AWhat, Code, SysErrorMessage(Code)]);
end;

function TWindowsWinHttpTransport.LastError: string;
begin
  Result := FLastError;
end;

procedure TWindowsWinHttpTransport.Cancel;
begin
  InterlockedExchange(FCancelled, 1);
end;

function TWindowsWinHttpTransport.Cancelled: Boolean;
begin
  Result := InterlockedCompareExchange(FCancelled, 0, 0) <> 0;
end;

function TWindowsWinHttpTransport.Send(const AMethod, AUrl, AHeaders: string;
  const ABody: UTF8String; out AResponse: UTF8String): Integer;
var
  Body: Pointer;
  BodyLength: DWORD;
  Chunk: array[0..4095] of Byte;
  Connect: Pointer;
  Filled: Integer;
  Flags: DWORD;
  Host: WideString;
  Path: WideString;
  Port: Word;
  Read: DWORD;
  Request: Pointer;
  RequestHeaders: WideString;
  Secure: Boolean;
  Status: DWORD;
  StatusSize: DWORD;
  Verb: WideString;
begin
  Result := 0;
  AResponse := '';
  if Cancelled then Exit;
  Filled := 0;
  FLastError := '';
  if not SplitUrl(AUrl, Host, Port, Path, Secure) then
  begin
    FLastError := 'The address could not be understood: ' + AUrl;
    Exit;
  end;

  Connect := WinHttpConnect(FSession, PWideChar(Host), Port, 0);
  if Connect = nil then
  begin
    Fail('WinHTTP connect failed');
    Exit;
  end;
  try
    Flags := 0;
    if Secure then
      Flags := WINHTTP_FLAG_SECURE;
    Verb := WideString(AMethod);
    Request := WinHttpOpenRequest(Connect, PWideChar(Verb), PWideChar(Path),
      nil, nil, nil, Flags);
    if Request = nil then
    begin
      Fail('WinHTTP request failed');
      Exit;
    end;
    try
      if not ConfigureRequest(Request,AUrl) then Exit;
      WinHttpSetTimeouts(Request, FTimeoutMilliseconds, FTimeoutMilliseconds, FTimeoutMilliseconds, FTimeoutMilliseconds);
      if Cancelled then Exit;
      RequestHeaders := WideString(AHeaders);
      Body := nil;
      BodyLength := 0;
      if Length(ABody) > 0 then
      begin
        Body := @ABody[1];
        BodyLength := Length(ABody);
      end;
      if not WinHttpSendRequest(Request,
        PWideChar(RequestHeaders), Length(RequestHeaders),
        Body, BodyLength, BodyLength, 0) then
      begin
        Fail('WinHTTP send failed');
        Exit;
      end;
      if Cancelled then Exit;
      if not WinHttpReceiveResponse(Request, nil) then
      begin
        Fail('WinHTTP receive failed');
        Exit;
      end;
      Status := 0;
      if Cancelled then Exit;
      StatusSize := SizeOf(Status);
      if not WinHttpQueryHeaders(Request,
        WINHTTP_QUERY_STATUS_CODE or WINHTTP_QUERY_FLAG_NUMBER, nil, @Status,
        @StatusSize, nil) then
      begin
        Fail('WinHTTP status query failed');
        Exit;
      end;
      if (Status=502) and Assigned(FAdapter) then begin
        FLastError:='Proxy connection failed. Check the proxy address, availability and TLS certificate.';
        Result:=502;Exit;
      end;
      if Status=407 then begin
        FLastError:='Proxy authentication failed (HTTP 407). Check the proxy username and password.';
        Result:=407; Exit;
      end;
      repeat
        if Cancelled then Exit;
        Read := 0;
        if not WinHttpReadData(Request, @Chunk[0], Length(Chunk), @Read) then
        begin
          Fail('WinHTTP read failed');
          Exit;
        end;
        if Read > 0 then
        begin
          if (FMaxResponse>0) and (Filled+Int64(Read)>FMaxResponse) then
          begin FLastError:='HTTP response exceeds the configured limit';Result:=0;Exit;end;
          { Copied by length, never as a C string. The buffer carries no
            terminator, and reading one answer as if it had one truncated it
            at whatever byte happened to be zero - which the rendezvous, whose
            answers fit in one short line, never noticed. A NetBird answer
            spans several of these. }
          SetLength(AResponse, Filled + Integer(Read));
          Move(Chunk[0], AResponse[Filled + 1], Read);
          Inc(Filled, Integer(Read));
        end;
      until Read = 0;
      Result := Integer(Status);
    finally
      WinHttpCloseHandle(Request);
    end;
  finally
    WinHttpCloseHandle(Connect);
  end;
end;

function TWindowsWinHttpTransport.Post(const AUrl: string;
  out AResponse: UTF8String): Integer;
begin
  Result := Send('POST', AUrl, '', '', AResponse);
end;

function TWindowsWinHttpTransport.OpenSocket(
  const AUrl: string): IRendezvousSocket;
var
  Connect: Pointer;
  Flags: DWORD;
  Host: WideString;
  Path: WideString;
  Port: Word;
  Request: Pointer;
  Secure: Boolean;
  Socket: Pointer;
  Status: DWORD;
  StatusSize: DWORD;
begin
  Result := nil;
  FLastError := '';
  if Cancelled then Exit;
  if not SplitUrl(AUrl, Host, Port, Path, Secure) then
  begin
    FLastError := 'The rendezvous address could not be understood: ' + AUrl;
    Exit;
  end;

  Connect := WinHttpConnect(FSession, PWideChar(Host), Port, 0);
  if Connect = nil then
  begin
    Fail('WinHTTP connect failed');
    Exit;
  end;

  Flags := 0;
  if Secure then
    Flags := WINHTTP_FLAG_SECURE;
  Request := WinHttpOpenRequest(Connect, 'GET', PWideChar(Path), nil, nil,
    nil, Flags);
  if Request = nil then
  begin
    Fail('WinHTTP request failed');
    WinHttpCloseHandle(Connect);
    Exit;
  end;

  if not ConfigureRequest(Request,AUrl) then begin
    WinHttpCloseHandle(Request);WinHttpCloseHandle(Connect);Exit;
  end;

  { The request has to be marked as an upgrade before it is sent; afterwards
    is too late, and WinHttpWebSocketCompleteUpgrade would refuse it. }
  if not WinHttpSetOption(Request, WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET, nil,
    0) then
  begin
    Fail('WinHTTP upgrade option failed');
    WinHttpCloseHandle(Request);
    WinHttpCloseHandle(Connect);
    Exit;
  end;

  WinHttpSetTimeouts(Request, FTimeoutMilliseconds, FTimeoutMilliseconds, FTimeoutMilliseconds, FTimeoutMilliseconds);
  if Cancelled or
    not WinHttpSendRequest(Request, nil, 0, nil, 0, 0, 0) or
    Cancelled or not WinHttpReceiveResponse(Request, nil) or Cancelled then
  begin
    Fail('WinHTTP upgrade failed');
    WinHttpCloseHandle(Request);
    WinHttpCloseHandle(Connect);
    Exit;
  end;

  { Microsoft's documentation is explicit that the upgrade may be completed
    only on a 101, and that calling it on any other status fails. Reading the
    status first also turns a refusal by the rendezvous - a bad identity, a
    spent allowance - into a number we can report rather than a null handle. }
  Status := 0;
  StatusSize := SizeOf(Status);
  if not WinHttpQueryHeaders(Request,
    WINHTTP_QUERY_STATUS_CODE or WINHTTP_QUERY_FLAG_NUMBER, nil, @Status,
    @StatusSize, nil) then
  begin
    Fail('WinHTTP status query failed');
    WinHttpCloseHandle(Request);
    WinHttpCloseHandle(Connect);
    Exit;
  end;
  if Status <> 101 then
  begin
    if Status=407 then
      FLastError:='Proxy authentication failed (HTTP 407). Check the proxy username and password.'
    else if (Status=502) and Assigned(FAdapter) then
      FLastError:='Proxy connection failed. Check the proxy address, availability and TLS certificate.'
    else FLastError := Format('The rendezvous refused the session socket: HTTP %d', [Status]);
    WinHttpCloseHandle(Request);
    WinHttpCloseHandle(Connect);
    Exit;
  end;

  Socket := WinHttpWebSocketCompleteUpgrade(Request, 0);
  if Socket = nil then
  begin
    Fail('WinHTTP websocket upgrade failed');
    WinHttpCloseHandle(Request);
    WinHttpCloseHandle(Connect);
    Exit;
  end;
  Result := TWinHttpWebSocket.Create(Connect, Request, Socket);
  (Result as TWinHttpWebSocket).FAdapter:=FAdapter;
end;

constructor TWinHttpSocketReader.Create(AOwner: TWinHttpWebSocket);
begin
  FOwner := AOwner;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TWinHttpSocketReader.Execute;
var
  BufferType: DWORD;
  Chunk: array[0..8191] of AnsiChar;
  Message: UTF8String;
  Outcome: DWORD;
  Read: DWORD;
begin
  Message := '';
  while not Terminated do
  begin
    Read := 0;
    BufferType := 0;
    Outcome := WinHttpWebSocketReceive(FOwner.FSocket, @Chunk[0],
      Length(Chunk), @Read, @BufferType);
    if Outcome = ERROR_WINHTTP_OPERATION_CANCELLED then
    begin
      FOwner.ReaderFinished('');
      Exit;
    end;
    if Outcome <> ERROR_SUCCESS then
    begin
      FOwner.ReaderFinished(Format('WinHTTP websocket receive failed: %d %s',
        [Outcome, SysErrorMessage(Outcome)]));
      Exit;
    end;
    if BufferType = WINHTTP_WEB_SOCKET_CLOSE_BUFFER_TYPE then
    begin
      FOwner.ReaderFinished('The rendezvous closed the session socket');
      Exit;
    end;
    if Read > 0 then
      Message := Message + Copy(UTF8String(PAnsiChar(@Chunk[0])), 1, Read);
    { A message may arrive in fragments, and only the last one is a message
      buffer. Delivering a fragment would hand the caller half a sentence. }
    if (BufferType = WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE) or
      (BufferType = WINHTTP_WEB_SOCKET_BINARY_MESSAGE_BUFFER_TYPE) then
    begin
      FOwner.Deliver(Message);
      Message := '';
    end;
  end;
  FOwner.ReaderFinished('');
end;

constructor TWinHttpWebSocket.Create(AConnect, ARequest, ASocket: Pointer);
begin
  inherited Create;
  FConnect := AConnect;
  FRequest := ARequest;
  FSocket := ASocket;
  InitCriticalSection(FLock);
  FArrived := RTLEventCreate;
  FReader := TWinHttpSocketReader.Create(Self);
end;

destructor TWinHttpWebSocket.Destroy;
begin
  Close;
  if FReader <> nil then
  begin
    { The close above should cancel the pending read - Microsoft documents
      ERROR_WINHTTP_OPERATION_CANCELLED as what a receive returns for it - but
      a socket the peer has already torn down has been seen not to cancel, and
      an unbounded wait here hangs the process during teardown. So: wait
      briefly for the polite ending, then close the handle underneath the
      reader, which is what WinHTTP offers to abort an operation outright. }
    if WaitForSingleObject(FReader.Handle, READER_EXIT_TIMEOUT_MS) <>
      WAIT_OBJECT_0 then
    begin
      if FSocket <> nil then
      begin
        WinHttpCloseHandle(FSocket);
        FSocket := nil;
      end;
    end;
    FReader.WaitFor;
    FreeAndNil(FReader);
  end;
  if FSocket <> nil then
  begin
    WinHttpCloseHandle(FSocket);
    FSocket := nil;
  end;
  if FRequest <> nil then
  begin
    WinHttpCloseHandle(FRequest);
    FRequest := nil;
  end;
  if FConnect <> nil then
  begin
    WinHttpCloseHandle(FConnect);
    FConnect := nil;
  end;
  RTLEventDestroy(FArrived);
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TWinHttpWebSocket.Deliver(const AText: UTF8String);
begin
  EnterCriticalSection(FLock);
  try
    SetLength(FPending, Length(FPending) + 1);
    FPending[High(FPending)] := AText;
  finally
    LeaveCriticalSection(FLock);
  end;
  RTLEventSetEvent(FArrived);
end;

procedure TWinHttpWebSocket.ReaderFinished(const AFailure: string);
begin
  EnterCriticalSection(FLock);
  try
    FEnded := True;
    if (AFailure <> '') and (FLastError = '') then
      FLastError := AFailure;
  finally
    LeaveCriticalSection(FLock);
  end;
  RTLEventSetEvent(FArrived);
end;

function TWinHttpWebSocket.TakePending(out AText: UTF8String): Boolean;
var
  Index: Integer;
begin
  AText := '';
  EnterCriticalSection(FLock);
  try
    Result := Length(FPending) > 0;
    if not Result then
      Exit;
    AText := FPending[0];
    for Index := 1 to High(FPending) do
      FPending[Index - 1] := FPending[Index];
    SetLength(FPending, Length(FPending) - 1);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWinHttpWebSocket.LastError: string;
begin
  Result := FLastError;
end;

procedure TWinHttpWebSocket.SendText(const AText: UTF8String);
var
  Outcome: DWORD;
  Payload: Pointer;
begin
  FLastError := '';
  if FSocket = nil then
  begin
    FLastError := 'The session socket is closed';
    Exit;
  end;
  if Length(AText) = 0 then
    Payload := nil
  else
    Payload := @AText[1];
  Outcome := WinHttpWebSocketSend(FSocket,
    WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE, Payload, Length(AText));
  if Outcome <> ERROR_SUCCESS then
    FLastError := Format('WinHTTP websocket send failed: %d %s',
      [Outcome, SysErrorMessage(Outcome)]);
end;

{ Waits for what the reader has delivered. The deadline is ours, not
  WinHTTP's: a message already in hand is returned at once, and a socket whose
  reader has finished is reported closed rather than waited on. }
function TWinHttpWebSocket.ReceiveText(ATimeoutMilliseconds: Cardinal;
  out AText: UTF8String): TRendezvousReceive;
var
  Ended: Boolean;
begin
  AText := '';
  if TakePending(AText) then
  begin
    Result := rrMessage;
    Exit;
  end;
  EnterCriticalSection(FLock);
  try
    Ended := FEnded;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Ended then
  begin
    Result := rrClosed;
    Exit;
  end;

  { Cleared before waiting. An RTL event stays set until it is reset, so a
    signal left over from a message already taken made every later wait return
    at once - a five second poll came back empty in microseconds, and a peer
    that answered a moment later looked like a peer that never answered. The
    queue is checked again afterwards because a message can arrive between the
    reset and the wait. }
  RTLEventResetEvent(FArrived);
  if TakePending(AText) then
  begin
    Result := rrMessage;
    Exit;
  end;
  RTLEventWaitFor(FArrived, ATimeoutMilliseconds);
  if TakePending(AText) then
  begin
    Result := rrMessage;
    Exit;
  end;
  EnterCriticalSection(FLock);
  try
    Ended := FEnded;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Ended then
    Result := rrClosed
  else
    Result := rrTimeout;
end;

{ Closing is also how a pending read is interrupted: Microsoft documents
  ERROR_WINHTTP_OPERATION_CANCELLED as what a receive returns when this is
  called from elsewhere, and it is the only documented way to end one. }
procedure TWinHttpWebSocket.Close;
begin
  if (FSocket = nil) or FClosing then
    Exit;
  FClosing := True;
  WinHttpWebSocketClose(FSocket, WINHTTP_WEB_SOCKET_SUCCESS_CLOSE_STATUS, nil,
    0);
end;

{ Closing the handle rather than the conversation.

  Close waits for the other end to answer the closing handshake, which is the
  right thing when the owner is winding down in its own time and the wrong
  thing entirely when another thread needs this read to end now: whoever asked
  would wait out the handshake themselves. Closing the handle is what WinHTTP
  offers to abort an operation outright, and the reader sitting in a receive
  comes straight back out of it. It is the same move the destructor already
  makes when the polite ending does not arrive in time.

  The handle is taken and cleared under the lock, so two callers cannot close
  it twice and the reader sees nil rather than a handle that has gone. }
procedure TWinHttpWebSocket.Abort;
var
  Doomed: Pointer;
begin
  EnterCriticalSection(FLock);
  try
    Doomed := FSocket;
    FSocket := nil;
    FClosing := True;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Doomed <> nil then
    WinHttpCloseHandle(Doomed);
  { So a caller waiting on the next message stops waiting. }
  RTLEventSetEvent(FArrived);
end;

end.
