unit LetsAssistIdentityDial;
{$mode objfpc}{$H+}{$interfaces corba}
interface
uses LetsAssistLog;
type
  { Borrowed backend; the owner must cancel/free the flow before the backend. }
  ILanIdentityLookup = interface
    procedure BeginLookup(const ID: string);
    procedure CancelLookup;
    function Lookup(out Host, Fingerprint: string; out Port: Word): Integer;
  end;

  TIdentityDialResult = (idrNone, idrWaiting, idrCancelled, idrLan, idrPublic);
  TIdentityDialEndpoint = record
    Host, Fingerprint: string;
    Port: Word;
  end;

  { UI-thread coordinator extracted from MainForm's Windows LAN-first dial.
    Authentication, certificate binding and public admission stay with their
    existing controllers; a LAN miss never weakens those checks. }
  TIdentityDial = class
  private
    FLookup: ILanIdentityLookup;
    FLogger: ILogger;
    FPending: Boolean;
    FTarget: string;
    procedure Log(Level: TLogLevel; const Detail: string);
  public
    constructor Create(Logger: ILogger = nil);
    destructor Destroy; override;
    function Start(const Target: string; Lookup: ILanIdentityLookup): TIdentityDialResult;
    function Poll(Allowed: Boolean; out Endpoint: TIdentityDialEndpoint): TIdentityDialResult;
    procedure Cancel;
    property Pending: Boolean read FPending;
    property Target: string read FTarget;
  end;
implementation
uses SysUtils;

constructor TIdentityDial.Create(Logger: ILogger);
begin inherited Create; FLogger := Logger; end;

destructor TIdentityDial.Destroy;
begin Cancel; inherited Destroy; end;

procedure TIdentityDial.Log(Level: TLogLevel; const Detail: string);
begin if Assigned(FLogger) then FLogger.Log(Level, Detail); end;

procedure TIdentityDial.Cancel;
var Lookup: ILanIdentityLookup;
begin
  FPending := False;
  Lookup := FLookup; FLookup := nil;
  if Assigned(Lookup) then Lookup.CancelLookup;
end;

function TIdentityDial.Start(const Target: string; Lookup: ILanIdentityLookup): TIdentityDialResult;
begin
  Cancel;
  FTarget := Target;
  FLookup := Lookup;
  if not Assigned(FLookup) then Exit(idrPublic);
  try
    FLookup.BeginLookup(Target);
    FPending := True;
    Log(llInfo, 'LAN ID discovery started');
    Result := idrWaiting;
  except on E: Exception do begin
    Cancel;
    Log(llWarning, 'LAN discovery unavailable: ' + E.Message);
    Result := idrPublic;
  end; end;
end;

function TIdentityDial.Poll(Allowed: Boolean; out Endpoint: TIdentityDialEndpoint): TIdentityDialResult;
var Status: Integer;
begin
  Endpoint := Default(TIdentityDialEndpoint);
  if not FPending then Exit(idrNone);
  if not Allowed then begin Cancel; Exit(idrCancelled); end;
  Status := FLookup.Lookup(Endpoint.Host, Endpoint.Fingerprint, Endpoint.Port);
  if Status < 0 then begin
    Endpoint := Default(TIdentityDialEndpoint);
    Exit(idrWaiting);
  end;
  Cancel;
  if Status = 0 then begin
    Endpoint := Default(TIdentityDialEndpoint);
    Log(llInfo, 'LAN ID discovery timed out; continuing with public rendezvous');
    Exit(idrPublic);
  end;
  Result := idrLan;
end;
end.
