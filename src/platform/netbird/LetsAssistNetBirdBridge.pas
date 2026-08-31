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
    function Open(const ADeviceName, ASetupKey, AManagementUrl,
      AStatePath: string): TNetBirdResult;
    function Start(ATimeoutSeconds: Integer): TNetBirdResult;
    function Stop(ATimeoutSeconds: Integer): TNetBirdResult;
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
    AStatePath: PAnsiChar; AHandle: PQWord): Integer; cdecl;
  TNetBirdStart = function(AHandle: QWord; ATimeoutSeconds: Integer): Integer;
    cdecl;
  TNetBirdStop = function(AHandle: QWord; ATimeoutSeconds: Integer): Integer;
    cdecl;
  TNetBirdClose = function(AHandle: QWord): Integer; cdecl;

var
  NetBirdLastError: TNetBirdLastError = nil;
  NetBirdStringFree: TNetBirdStringFree = nil;
  NetBirdVersion: TNetBirdVersion = nil;
  NetBirdOpen: TNetBirdOpen = nil;
  NetBirdStart: TNetBirdStart = nil;
  NetBirdStop: TNetBirdStop = nil;
  NetBirdClose: TNetBirdClose = nil;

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
var
  Raw: PAnsiChar;
begin
  Result := '';
  if not Assigned(NetBirdLastError) then
    Exit;
  Raw := NetBirdLastError();
  if Raw = nil then
    Exit;
  try
    Result := string(AnsiString(Raw));
  finally
    NetBirdStringFree(Raw);
  end;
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
  AManagementUrl, AStatePath: string): TNetBirdResult;
var
  DeviceName: AnsiString;
  ManagementUrl: AnsiString;
  SetupKey: AnsiString;
  StatePath: AnsiString;
begin
  DeviceName := AnsiString(ADeviceName);
  SetupKey := AnsiString(ASetupKey);
  ManagementUrl := AnsiString(AManagementUrl);
  StatePath := AnsiString(AStatePath);
  Result := DecodeResult(NetBirdOpen(PAnsiChar(DeviceName),
    PAnsiChar(SetupKey), PAnsiChar(ManagementUrl), PAnsiChar(StatePath),
    @FHandle));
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

end.
