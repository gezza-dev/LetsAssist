unit MsQuicApi;

{$mode objfpc}{$H+}
{$packrecords c}

interface

uses
  ctypes,
  Dynlibs,
  MsQuicTypes,
  SysUtils;

type
  EMsQuic = class(Exception);

  TMsQuicOpenVersion = function(AVersion: cuint32;
    out AApiTable: Pointer): TQuicStatus; cdecl;
  TMsQuicClose = procedure(AApiTable: Pointer); cdecl;

  TQuicSetCallbackHandler = procedure(AHandle: HQUIC; AHandler,
    AContext: Pointer); cdecl;
  TQuicSetParam = function(AHandle: HQUIC; AParam,
    ABufferLength: cuint32; ABuffer: Pointer): TQuicStatus; cdecl;
  TQuicGetParam = function(AHandle: HQUIC; AParam: cuint32;
    var ABufferLength: cuint32; ABuffer: Pointer): TQuicStatus; cdecl;
  TQuicRegistrationOpen = function(AConfig: PQuicRegistrationConfig;
    out ARegistration: HQUIC): TQuicStatus; cdecl;
  TQuicRegistrationClose = procedure(ARegistration: HQUIC); cdecl;
  TQuicConfigurationOpen = function(ARegistration: HQUIC;
    AAlpnBuffers: PQuicBuffer; AAlpnBufferCount: cuint32;
    ASettings: PQuicSettings; ASettingsSize: cuint32; AContext: Pointer;
    out AConfiguration: HQUIC): TQuicStatus; cdecl;
  TQuicConfigurationClose = procedure(AConfiguration: HQUIC); cdecl;
  TQuicConfigurationLoadCredential = function(AConfiguration: HQUIC;
    ACredentialConfig: PQuicCredentialConfig): TQuicStatus; cdecl;
  TQuicListenerOpen = function(ARegistration: HQUIC; AHandler,
    AContext: Pointer; out AListener: HQUIC): TQuicStatus; cdecl;
  TQuicListenerClose = procedure(AListener: HQUIC); cdecl;
  TQuicListenerStart = function(AListener: HQUIC;
    AAlpnBuffers: PQuicBuffer; AAlpnBufferCount: cuint32;
    ALocalAddress: PQuicAddr): TQuicStatus; cdecl;
  TQuicListenerStop = procedure(AListener: HQUIC); cdecl;
  TQuicConnectionOpen = function(ARegistration: HQUIC; AHandler,
    AContext: Pointer; out AConnection: HQUIC): TQuicStatus; cdecl;
  TQuicConnectionClose = procedure(AConnection: HQUIC); cdecl;
  TQuicConnectionShutdown = procedure(AConnection: HQUIC; AFlags: cuint32;
    AErrorCode: QWord); cdecl;
  TQuicConnectionStart = function(AConnection, AConfiguration: HQUIC;
    AFamily: TQuicAddressFamily; AServerName: PAnsiChar;
    AServerPort: cuint16): TQuicStatus; cdecl;
  TQuicConnectionSetConfiguration = function(AConnection,
    AConfiguration: HQUIC): TQuicStatus; cdecl;
  TQuicStreamOpen = function(AConnection: HQUIC; AFlags: cuint32;
    AHandler, AContext: Pointer; out AStream: HQUIC): TQuicStatus; cdecl;
  TQuicStreamClose = procedure(AStream: HQUIC); cdecl;
  TQuicStreamStart = function(AStream: HQUIC;
    AFlags: cuint32): TQuicStatus; cdecl;
  TQuicStreamShutdown = function(AStream: HQUIC; AFlags: cuint32;
    AErrorCode: QWord): TQuicStatus; cdecl;
  TQuicStreamSend = function(AStream: HQUIC; ABuffers: PQuicBuffer;
    ABufferCount, AFlags: cuint32; AClientContext: Pointer): TQuicStatus; cdecl;
  TQuicConnectionCertificateValidationComplete = function(
    AConnection: HQUIC; AResult: Byte; ATlsAlert: cuint16): TQuicStatus; cdecl;

  PMsQuicApiTable = ^TMsQuicApiTable;
  TMsQuicApiTable = record
    SetContext: Pointer;
    GetContext: Pointer;
    SetCallbackHandler: TQuicSetCallbackHandler;
    SetParam: TQuicSetParam;
    GetParam: TQuicGetParam;
    RegistrationOpen: TQuicRegistrationOpen;
    RegistrationClose: TQuicRegistrationClose;
    RegistrationShutdown: Pointer;
    ConfigurationOpen: TQuicConfigurationOpen;
    ConfigurationClose: TQuicConfigurationClose;
    ConfigurationLoadCredential: TQuicConfigurationLoadCredential;
    ListenerOpen: TQuicListenerOpen;
    ListenerClose: TQuicListenerClose;
    ListenerStart: TQuicListenerStart;
    ListenerStop: TQuicListenerStop;
    ConnectionOpen: TQuicConnectionOpen;
    ConnectionClose: TQuicConnectionClose;
    ConnectionShutdown: TQuicConnectionShutdown;
    ConnectionStart: TQuicConnectionStart;
    ConnectionSetConfiguration: TQuicConnectionSetConfiguration;
    ConnectionSendResumptionTicket: Pointer;
    StreamOpen: TQuicStreamOpen;
    StreamClose: TQuicStreamClose;
    StreamStart: TQuicStreamStart;
    StreamShutdown: TQuicStreamShutdown;
    StreamSend: TQuicStreamSend;
    StreamReceiveComplete: Pointer;
    StreamReceiveSetEnabled: Pointer;
    DatagramSend: Pointer;
    ConnectionResumptionTicketValidationComplete: Pointer;
    ConnectionCertificateValidationComplete:
      TQuicConnectionCertificateValidationComplete;
    ConnectionOpenInPartition: Pointer;
  end;

  TMsQuicLibrary = class
  private
    FApiTable: PMsQuicApiTable;
    FClose: TMsQuicClose;
    FLibraryHandle: TLibHandle;
    procedure Reset;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Load(const ALibraryName: string);
    procedure Unload;
    function OpenRegistration(const AApplicationName: UTF8String): HQUIC;
    procedure CloseRegistration(var ARegistration: HQUIC);
    property ApiTable: PMsQuicApiTable read FApiTable;
  end;

function DefaultMsQuicLibraryName: string;

implementation

{$ifdef windows}
uses
  Windows;
{$endif}

function DefaultMsQuicLibraryName: string;
begin
  {$ifdef windows}
  Result := 'msquic.dll';
  {$else}
    {$ifdef darwin}
  Result := 'libmsquic.dylib';
    {$else}
  Result := 'libmsquic.so';
    {$endif}
  {$endif}
end;

constructor TMsQuicLibrary.Create;
begin
  inherited Create;
  Reset;
end;

destructor TMsQuicLibrary.Destroy;
begin
  Unload;
  inherited Destroy;
end;

procedure TMsQuicLibrary.Reset;
begin
  FLibraryHandle := Dynlibs.NilHandle;
  FApiTable := nil;
  FClose := nil;
end;

procedure TMsQuicLibrary.Load(const ALibraryName: string);
var
  {$ifdef windows}
  LoadErrorCode: DWORD;
  {$endif}
  OpenVersion: TMsQuicOpenVersion;
  Status: TQuicStatus;
begin
  if FLibraryHandle <> Dynlibs.NilHandle then
    raise EMsQuic.Create('MsQuic is already loaded');
  FLibraryHandle := Dynlibs.LoadLibrary(ALibraryName);
  if FLibraryHandle = Dynlibs.NilHandle then
  begin
    {$ifdef windows}
    LoadErrorCode := Windows.GetLastError;
    raise EMsQuic.CreateFmt('Unable to load %s: Win32 error %d: %s',
      [ALibraryName, LoadErrorCode, SysErrorMessage(LoadErrorCode)]);
    {$else}
    raise EMsQuic.CreateFmt('Unable to load %s', [ALibraryName]);
    {$endif}
  end;

  Pointer(OpenVersion) := Dynlibs.GetProcedureAddress(FLibraryHandle,
    'MsQuicOpenVersion');
  Pointer(FClose) := Dynlibs.GetProcedureAddress(FLibraryHandle,
    'MsQuicClose');
  if (not Assigned(OpenVersion)) or (not Assigned(FClose)) then
  begin
    Unload;
    raise EMsQuic.Create('Required MsQuic entry points are missing');
  end;

  Status := OpenVersion(QUIC_API_VERSION_2, Pointer(FApiTable));
  if QuicFailed(Status) then
  begin
    Unload;
    raise EMsQuic.CreateFmt('MsQuicOpenVersion failed: 0x%.8x', [Status]);
  end;
end;

procedure TMsQuicLibrary.Unload;
begin
  if Assigned(FApiTable) and Assigned(FClose) then
    FClose(FApiTable);
  FApiTable := nil;
  FClose := nil;
  if FLibraryHandle <> Dynlibs.NilHandle then
    Dynlibs.UnloadLibrary(FLibraryHandle);
  Reset;
end;

function TMsQuicLibrary.OpenRegistration(
  const AApplicationName: UTF8String): HQUIC;
var
  Config: TQuicRegistrationConfig;
  Status: TQuicStatus;
begin
  if not Assigned(FApiTable) then
    raise EMsQuic.Create('MsQuic is not loaded');
  Config := Default(TQuicRegistrationConfig);
  Config.AppName := PAnsiChar(AApplicationName);
  Config.ExecutionProfile := QUIC_EXECUTION_PROFILE_LOW_LATENCY;
  Result := nil;
  Status := FApiTable^.RegistrationOpen(@Config, Result);
  if QuicFailed(Status) then
    raise EMsQuic.CreateFmt('RegistrationOpen failed: 0x%.8x', [Status]);
end;

procedure TMsQuicLibrary.CloseRegistration(var ARegistration: HQUIC);
begin
  if Assigned(ARegistration) then
  begin
    FApiTable^.RegistrationClose(ARegistration);
    ARegistration := nil;
  end;
end;

end.
