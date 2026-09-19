unit LetsAssistRendezvousIdentity;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  LetsAssistRendezvousClient,
  LetsAssistRendezvousIntf,
  SysUtils;

{ Derive the public twelve-digit locator from the existing device signing key.
  This task is local and does not register the device with a project server. }

const
  LETSASSIST_RENDEZVOUS_URL = 'public://rendezvous';

type
  TRendezvousIdentityState = (
    riPending,
    { An identity is in hand - the one asked for, or another. }
    riAssigned,
    { Local derivation failed; preserve the existing identity. }
    riUnavailable
  );

  { Runs one local derivation and stops. Its result is read by whoever started it,
    whenever that suits them; nothing is called back on another thread. }
  TRendezvousIdentityTask = class(TThread)
  private
    FBaseUrl: string;
    FFailure: string;
    FIdentity: string;
    FLock: TRTLCriticalSection;
    FPreferred: string;
    FSigner: IRendezvousSigner;
    FState: TRendezvousIdentityState;
    FTransport: IRendezvousTransport;
    procedure Conclude(AState: TRendezvousIdentityState;
      const AIdentity, AFailure: string);
  protected
    procedure Execute; override;
  public
    constructor Create(const ABaseUrl, APreferredId: string;
      ATransport: IRendezvousTransport; ASigner: IRendezvousSigner);
    destructor Destroy; override;
    procedure Cancel;
    { The outcome so far. Safe to call from another thread at any time. }
    function Outcome(out AIdentity, AFailure: string):
      TRendezvousIdentityState;
  end;

implementation

uses LetsAssistCrypto,LetsAssistPublicRendezvousCodec;

constructor TRendezvousIdentityTask.Create(const ABaseUrl,
  APreferredId: string; ATransport: IRendezvousTransport;
  ASigner: IRendezvousSigner);
begin
  InitCriticalSection(FLock);
  FBaseUrl := ABaseUrl;
  FPreferred := APreferredId;
  FTransport := ATransport;
  FSigner := ASigner;
  FState := riPending;
  FreeOnTerminate := False;
  inherited Create(False);
end;

destructor TRendezvousIdentityTask.Destroy;
begin
  inherited Destroy;
  DoneCriticalSection(FLock);
end;

procedure TRendezvousIdentityTask.Conclude(AState: TRendezvousIdentityState;
  const AIdentity, AFailure: string);
begin
  EnterCriticalSection(FLock);
  try
    FState := AState;
    FIdentity := AIdentity;
    FFailure := AFailure;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRendezvousIdentityTask.Execute;
var C:TOpaqueCryptoLibrary;
begin
 C:=nil;
 try
  try
   if Terminated then Exit;
   C:=TOpaqueCryptoLibrary.Create(IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)))+'letsassist_crypto.dll');
   Conclude(riAssigned,PublicIdentity(C,FSigner.DeviceKey),'');
  except on E:Exception do Conclude(riUnavailable,'','Local identity derivation failed: '+E.Message);end;
 finally C.Free;end;
end;

procedure TRendezvousIdentityTask.Cancel;
begin
  Terminate;
  FTransport.Cancel;
end;

function TRendezvousIdentityTask.Outcome(out AIdentity,
  AFailure: string): TRendezvousIdentityState;
begin
  EnterCriticalSection(FLock);
  try
    Result := FState;
    AIdentity := FIdentity;
    AFailure := FFailure;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
