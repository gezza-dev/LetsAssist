unit LetsAssistRendezvousIdentity;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  LetsAssistRendezvousClient,
  LetsAssistRendezvousIntf,
  SysUtils;

{ Asking the rendezvous for this machine's nine-digit identity, off the user
  interface thread.

  The application must start and be usable whether or not the rendezvous can
  be reached. A machine on a local network with no route to the internet is
  still a machine that can be assisted by address, and an identity that has
  not arrived yet is a missing convenience rather than a failure - so this
  runs in the background and reports back, and nothing waits for it. }

const
  LETSASSIST_RENDEZVOUS_URL = 'https://rendezvous.letsassist.net';

type
  TRendezvousIdentityState = (
    riPending,
    { An identity is in hand - the one asked for, or another. }
    riAssigned,
    { The rendezvous could not be reached or refused. The machine keeps
      whatever locator it had. }
    riUnavailable
  );

  { Runs one claim and stops. Its result is read by whoever started it,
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
    { The outcome so far. Safe to call from another thread at any time. }
    function Outcome(out AIdentity, AFailure: string):
      TRendezvousIdentityState;
  end;

implementation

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
var
  Client: TRendezvousClient;
begin
  Client := nil;
  try
    Client := TRendezvousClient.Create(FBaseUrl, FTransport, FSigner);
    { The locator this machine already holds is asked for first, because it is
      written on a note beside the screen and read out over the telephone.
      Only if the rendezvous will not give it back is a new one taken. }
    if (FPreferred <> '') and Client.ClaimIdentity(FPreferred) then
    begin
      Conclude(riAssigned, Client.Identity, '');
      Exit;
    end;
    if Client.ClaimIdentity('') then
      Conclude(riAssigned, Client.Identity, '')
    else
      Conclude(riUnavailable, '', Client.LastError);
  except
    on E: Exception do
      Conclude(riUnavailable, '', E.ClassName + ': ' + E.Message);
  end;
  Client.Free;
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
