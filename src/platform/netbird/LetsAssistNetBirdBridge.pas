unit LetsAssistNetBirdBridge;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

{ A hand-declared binding to the Go bridge around NetBird's embedded client,
  in the same shape as the Rust crypto binding: the library is loaded at run
  time, every entry point is resolved by name, and nothing allocated on one
  side is freed on the other.

  Loaded on demand rather than linked, because the library is large and an
  installation without it must still start - a peer that cannot reach the
  overlay is a degraded LetsAssist, not a broken one. }

type
  ENetBirdBridge = class(Exception);

  TNetBirdResult = (
    nbrOk,
    nbrInvalidArguments,
    nbrOpenFailed,
    nbrUnknownHandle,
    nbrStartFailed,
    nbrStopFailed,
    nbrAlreadyStarted,
    nbrNotStarted,
    nbrListenFailed,
    nbrSendFailed,
    nbrReceiveFailed,
    nbrRelayFailed,
    nbrRelayRunning,
    nbrUnexpected
  );

  TLetsAssistNetBirdBridge = class
  private
    FHandle: QWord;
    FLibrary: TLibHandle;
    FOpened: Boolean;
    function TakeLastError: string;
  public
    constructor Create(const ALibraryPath: string);
    destructor Destroy; override;
    { The bridge's own build identity, so a mismatched or stale library is a
      readable failure rather than a crash somewhere later. }
    function Version: string;
    { Builds the client without joining anything. Stops short of Start, which
      is the first call that needs a real setup key. }
    { AConfigPath is what makes an enrolment persistent: NetBird holds the
      config in memory when it is empty, and the config is where the WireGuard
      identity lives. Left empty, every run registers as a new peer and spends
      another use of the setup key. }
    function Open(const ADeviceName, ASetupKey, AManagementUrl, AConfigPath,
      AStatePath: string): TNetBirdResult;
    function Start(ATimeoutSeconds: Integer): TNetBirdResult;
    function Stop(ATimeoutSeconds: Integer): TNetBirdResult;
    { The address this peer was given on the overlay and how many others it
      can see - together, the proof that an enrolment happened. }
    function Status: string;
    function Listen(const AAddress: string): TNetBirdResult;
    function Send(const ATarget, APayload: string): TNetBirdResult;
    { One datagram as 'sender|payload', or an empty string on timeout. }
    function Receive(ATimeoutSeconds: Integer): string;
    { Opens the loopback relay: a local UDP socket MsQuic talks to as if it
      were the peer, joined to a socket on the overlay, which is the peer.
      MsQuic in 2.5.8 cannot be handed a foreign datapath, so this is what
      makes the overlay reachable to it at all.

      One end of each direction is known and the other is learned from the
      first datagram seen. The technician sets AOverlayTarget - the assisted
      peer's overlay address - and lets the relay learn where its own MsQuic
      calls from. The assisted machine sets ALocalTarget - its own MsQuic
      listener - and lets the relay learn who reached it over the overlay.

      ALocalPort reports the loopback port that was bound, which is what the
      technician's MsQuic then dials. }
    function RelayStart(const ALocalBind, ALocalTarget, AOverlayBind,
      AOverlayTarget: string; out ALocalPort: Integer): TNetBirdResult;
    { What the relay has carried, which is the only way to tell a silent
      overlay from a silent MsQuic. Empty when no relay is running. }
    function RelayStats: string;
    function RelayStop: TNetBirdResult;
    { How this machine is reaching each peer it knows about: one line each,
      saying whether the path is direct or relayed and how it was found.

      Nothing else can answer that. The loopback relay is present either way,
      and a session over NetBird's relay looks from above exactly like one
      over a hole punched through two address translators - and feels nothing
      like it. }
    function Peers: string;
    property LastError: string read TakeLastError;
  end;

function NetBirdResultName(AResult: TNetBirdResult): string;

implementation

uses
  DynLibs;

type
  TNetBirdLastError = function: PAnsiChar; cdecl;
  TNetBirdStringFree = procedure(AValue: PAnsiChar); cdecl;
  TNetBirdVersion = function: PAnsiChar; cdecl;
  TNetBirdOpen = function(ADeviceName, ASetupKey, AManagementUrl,
    AConfigPath, AStatePath: PAnsiChar; AHandle: PQWord): Integer; cdecl;
  TNetBirdStart = function(AHandle: QWord; ATimeoutSeconds: Integer): Integer;
    cdecl;
  TNetBirdStop = function(AHandle: QWord; ATimeoutSeconds: Integer): Integer;
    cdecl;
  TNetBirdClose = function(AHandle: QWord): Integer; cdecl;
  TNetBirdStatus = function(AHandle: QWord): PAnsiChar; cdecl;
  TNetBirdListen = function(AHandle: QWord; AAddress: PAnsiChar): Integer;
    cdecl;
  TNetBirdSend = function(AHandle: QWord; ATarget, APayload: PAnsiChar):
    Integer; cdecl;
  TNetBirdReceive = function(AHandle: QWord; ATimeoutSeconds: Integer):
    PAnsiChar; cdecl;
  TNetBirdRelayStart = function(AHandle: QWord; ALocalBind, ALocalTarget,
    AOverlayBind, AOverlayTarget: PAnsiChar; ALocalPort: PInteger): Integer;
    cdecl;
  TNetBirdRelayStats = function(AHandle: QWord): PAnsiChar; cdecl;
  TNetBirdPeers = function(AHandle: QWord): PAnsiChar; cdecl;
  TNetBirdRelayStop = function(AHandle: QWord): Integer; cdecl;

var
  NetBirdLastError: TNetBirdLastError = nil;
  NetBirdStringFree: TNetBirdStringFree = nil;
  NetBirdVersion: TNetBirdVersion = nil;
  NetBirdOpen: TNetBirdOpen = nil;
  NetBirdStart: TNetBirdStart = nil;
  NetBirdStop: TNetBirdStop = nil;
  NetBirdClose: TNetBirdClose = nil;
  NetBirdStatus: TNetBirdStatus = nil;
  NetBirdListen: TNetBirdListen = nil;
  NetBirdSend: TNetBirdSend = nil;
  NetBirdReceive: TNetBirdReceive = nil;
  NetBirdRelayStart: TNetBirdRelayStart = nil;
  NetBirdRelayStats: TNetBirdRelayStats = nil;
  NetBirdPeers: TNetBirdPeers = nil;
  NetBirdRelayStop: TNetBirdRelayStop = nil;

{ Every Go-owned string is copied and handed straight back, so it is freed by
  the runtime that allocated it. }
function TakeGoString(ARaw: PAnsiChar): string;
begin
  Result := '';
  if ARaw = nil then
    Exit;
  try
    Result := string(AnsiString(ARaw));
  finally
    NetBirdStringFree(ARaw);
  end;
end;

function NetBirdResultName(AResult: TNetBirdResult): string;
begin
  case AResult of
    nbrOk: Result := 'OK';
    nbrInvalidArguments: Result := 'invalid arguments';
    nbrOpenFailed: Result := 'open failed';
    nbrUnknownHandle: Result := 'unknown handle';
    nbrStartFailed: Result := 'start failed';
    nbrStopFailed: Result := 'stop failed';
    nbrAlreadyStarted: Result := 'already started';
    nbrNotStarted: Result := 'not started';
    nbrListenFailed: Result := 'listen failed';
    nbrSendFailed: Result := 'send failed';
    nbrReceiveFailed: Result := 'receive failed';
    nbrRelayFailed: Result := 'relay failed';
    nbrRelayRunning: Result := 'the relay is already running';
  else
    Result := 'unexpected result';
  end;
end;

function DecodeResult(AValue: Integer): TNetBirdResult;
begin
  case AValue of
    0: Result := nbrOk;
    1: Result := nbrInvalidArguments;
    2: Result := nbrOpenFailed;
    3: Result := nbrUnknownHandle;
    4: Result := nbrStartFailed;
    5: Result := nbrStopFailed;
    6: Result := nbrAlreadyStarted;
    7: Result := nbrNotStarted;
    8: Result := nbrListenFailed;
    9: Result := nbrSendFailed;
    10: Result := nbrReceiveFailed;
    11: Result := nbrRelayFailed;
    12: Result := nbrRelayRunning;
  else
    Result := nbrUnexpected;
  end;
end;

constructor TLetsAssistNetBirdBridge.Create(const ALibraryPath: string);

  function Resolve(const AName: string): Pointer;
  begin
    Result := GetProcedureAddress(FLibrary, AName);
    if Result = nil then
      raise ENetBirdBridge.CreateFmt(
        'NetBird bridge entry point is missing: %s', [AName]);
  end;

begin
  inherited Create;
  FLibrary := LoadLibrary(ALibraryPath);
  if FLibrary = NilHandle then
    raise ENetBirdBridge.CreateFmt('NetBird bridge could not be loaded: %s',
      [ALibraryPath]);
  NetBirdLastError := TNetBirdLastError(Resolve('la_netbird_last_error'));
  NetBirdStringFree := TNetBirdStringFree(Resolve('la_netbird_string_free'));
  NetBirdVersion := TNetBirdVersion(Resolve('la_netbird_version'));
  NetBirdOpen := TNetBirdOpen(Resolve('la_netbird_open'));
  NetBirdStart := TNetBirdStart(Resolve('la_netbird_start'));
  NetBirdStop := TNetBirdStop(Resolve('la_netbird_stop'));
  NetBirdClose := TNetBirdClose(Resolve('la_netbird_close'));
  NetBirdStatus := TNetBirdStatus(Resolve('la_netbird_status'));
  NetBirdListen := TNetBirdListen(Resolve('la_netbird_listen'));
  NetBirdSend := TNetBirdSend(Resolve('la_netbird_send'));
  NetBirdReceive := TNetBirdReceive(Resolve('la_netbird_receive'));
  NetBirdRelayStart := TNetBirdRelayStart(Resolve('la_netbird_relay_start'));
  NetBirdRelayStats := TNetBirdRelayStats(Resolve('la_netbird_relay_stats'));
  NetBirdPeers := TNetBirdPeers(Resolve('la_netbird_peers'));
  NetBirdRelayStop := TNetBirdRelayStop(Resolve('la_netbird_relay_stop'));
  if ((GetEnvironmentVariable('LETSASSIST_HTTP_PROXY') <> '') or (GetEnvironmentVariable('LETSASSIST_PAC_URL') <> '')) and
    (Pos('/0.4-proxy-types', Version) = 0) then
    raise ENetBirdBridge.Create('Proxy mode requires the updated NetBird bridge');
end;

destructor TLetsAssistNetBirdBridge.Destroy;
begin
  if FOpened and Assigned(NetBirdClose) then
  begin
    NetBirdClose(FHandle);
    FOpened := False;
  end;
  if FLibrary <> NilHandle then
  begin
    { The library is left loaded deliberately. A Go runtime that has started
      its scheduler and its own threads does not unload cleanly, and there is
      nothing to gain from trying: the process is ending anyway. }
    FLibrary := NilHandle;
  end;
  inherited Destroy;
end;

{ Copies the Go-owned string and hands the original straight back, so the
  allocation is freed by the runtime that made it. }
function TLetsAssistNetBirdBridge.TakeLastError: string;
begin
  Result := '';
  if not Assigned(NetBirdLastError) then
    Exit;
  Result := TakeGoString(NetBirdLastError());
end;

function TLetsAssistNetBirdBridge.Version: string;
var
  Raw: PAnsiChar;
begin
  Result := '';
  Raw := NetBirdVersion();
  if Raw = nil then
    Exit;
  try
    Result := string(AnsiString(Raw));
  finally
    NetBirdStringFree(Raw);
  end;
end;

function TLetsAssistNetBirdBridge.Open(const ADeviceName, ASetupKey,
  AManagementUrl, AConfigPath, AStatePath: string): TNetBirdResult;
var
  ConfigPath: AnsiString;
  DeviceName: AnsiString;
  ManagementUrl: AnsiString;
  SetupKey: AnsiString;
  StatePath: AnsiString;
begin
  DeviceName := AnsiString(ADeviceName);
  SetupKey := AnsiString(ASetupKey);
  ManagementUrl := AnsiString(AManagementUrl);
  ConfigPath := AnsiString(AConfigPath);
  StatePath := AnsiString(AStatePath);
  Result := DecodeResult(NetBirdOpen(PAnsiChar(DeviceName),
    PAnsiChar(SetupKey), PAnsiChar(ManagementUrl), PAnsiChar(ConfigPath),
    PAnsiChar(StatePath), @FHandle));
  FOpened := Result = nbrOk;
end;

function TLetsAssistNetBirdBridge.Start(ATimeoutSeconds: Integer):
  TNetBirdResult;
begin
  if not FOpened then
  begin
    Result := nbrUnknownHandle;
    Exit;
  end;
  Result := DecodeResult(NetBirdStart(FHandle, ATimeoutSeconds));
end;

function TLetsAssistNetBirdBridge.Stop(ATimeoutSeconds: Integer):
  TNetBirdResult;
begin
  if not FOpened then
  begin
    Result := nbrUnknownHandle;
    Exit;
  end;
  Result := DecodeResult(NetBirdStop(FHandle, ATimeoutSeconds));
end;

function TLetsAssistNetBirdBridge.Status: string;
begin
  Result := '';
  if not FOpened then
    Exit;
  Result := TakeGoString(NetBirdStatus(FHandle));
end;

function TLetsAssistNetBirdBridge.Listen(const AAddress: string):
  TNetBirdResult;
var
  Address: AnsiString;
begin
  if not FOpened then
  begin
    Result := nbrUnknownHandle;
    Exit;
  end;
  Address := AnsiString(AAddress);
  Result := DecodeResult(NetBirdListen(FHandle, PAnsiChar(Address)));
end;

function TLetsAssistNetBirdBridge.Send(const ATarget, APayload: string):
  TNetBirdResult;
var
  Payload: AnsiString;
  Target: AnsiString;
begin
  if not FOpened then
  begin
    Result := nbrUnknownHandle;
    Exit;
  end;
  Target := AnsiString(ATarget);
  Payload := AnsiString(APayload);
  Result := DecodeResult(NetBirdSend(FHandle, PAnsiChar(Target),
    PAnsiChar(Payload)));
end;

function TLetsAssistNetBirdBridge.Receive(ATimeoutSeconds: Integer): string;
begin
  Result := '';
  if not FOpened then
    Exit;
  Result := TakeGoString(NetBirdReceive(FHandle, ATimeoutSeconds));
end;

function TLetsAssistNetBirdBridge.RelayStart(const ALocalBind, ALocalTarget,
  AOverlayBind, AOverlayTarget: string; out ALocalPort: Integer):
  TNetBirdResult;
var
  LocalBind: AnsiString;
  LocalTarget: AnsiString;
  OverlayBind: AnsiString;
  OverlayTarget: AnsiString;
begin
  ALocalPort := 0;
  if not FOpened then
  begin
    Result := nbrUnknownHandle;
    Exit;
  end;
  LocalBind := AnsiString(ALocalBind);
  LocalTarget := AnsiString(ALocalTarget);
  OverlayBind := AnsiString(AOverlayBind);
  OverlayTarget := AnsiString(AOverlayTarget);
  Result := DecodeResult(NetBirdRelayStart(FHandle, PAnsiChar(LocalBind),
    PAnsiChar(LocalTarget), PAnsiChar(OverlayBind), PAnsiChar(OverlayTarget),
    @ALocalPort));
end;

function TLetsAssistNetBirdBridge.RelayStats: string;
begin
  Result := '';
  if not FOpened then
    Exit;
  Result := TakeGoString(NetBirdRelayStats(FHandle));
end;

function TLetsAssistNetBirdBridge.RelayStop: TNetBirdResult;
begin
  if not FOpened then
  begin
    Result := nbrUnknownHandle;
    Exit;
  end;
  Result := DecodeResult(NetBirdRelayStop(FHandle));
end;

function TLetsAssistNetBirdBridge.Peers: string;
begin
  Result := '';
  if not FOpened then
    Exit;
  Result := TakeGoString(NetBirdPeers(FHandle));
end;

end.
