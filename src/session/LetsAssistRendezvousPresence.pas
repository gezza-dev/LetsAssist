unit LetsAssistRendezvousPresence;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  LetsAssistRendezvousClient,
  LetsAssistRendezvousIntf,
  SysUtils;

{ Being reachable by identity, for as long as the application runs.

  An assisted machine has to hold a connection to the rendezvous from the
  moment it starts: it is the only way a request can arrive at a machine whose
  address nobody knows. Cloudflare's hibernation makes that free - the socket
  stays attached while the object is evicted from memory - so the cost of
  waiting is not a reason to wait less.

  The connection is kept during a session too, but demoted: it carries
  presence and reconnection and nothing else. Everything that decides anything
  travels over QUIC. A rendezvous that turned hostile would then have no
  second way into a session that is already running.

  There is no keepalive. Cloudflare answers WebSocket ping frames itself
  without waking the object, and WinHTTP offers no way to send one, so a
  connection dropped by a proxy's idle timer is handled the same way as one
  dropped by the machine sleeping or changing network: by noticing and
  reconnecting. One mechanism, for every reason a connection ends. }

type
  TRendezvousPresenceState = (
    rpsConnecting,
    rpsAttached,
    rpsWaiting
  );

  TRendezvousPresence = class(TThread)
  private
    FBaseUrl: string;
    FCapabilities: string;
    { The connection this thread is using, so that whoever stops it can
      interrupt the read it is sitting in. Guarded by the same lock as
      everything else here, which is what keeps it from being read while the
      thread is putting it down. }
    FClient: TRendezvousClient;
    FIdentity: string;
    FInbound: array of TRendezvousEvent;
    FLastFailure: string;
    FLock: TRTLCriticalSection;
    FOutbound: array of UTF8String;
    FRole: TRendezvousRole;
    FSigner: IRendezvousSigner;
    FState: TRendezvousPresenceState;
    FTransport: IRendezvousTransport;
    procedure Publish(const AEvent: TRendezvousEvent);
    procedure SetState(AState: TRendezvousPresenceState;
      const AFailure: string);
    function TakeOutbound(out APayload: UTF8String): Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const ABaseUrl, AIdentity: string;
      ARole: TRendezvousRole; const ACapabilities: string;
      ATransport: IRendezvousTransport; ASigner: IRendezvousSigner);
    destructor Destroy; override;
    { Takes the next thing that happened, if anything has. Called from the
      user interface thread; never blocks. }
    function NextEvent(out AEvent: TRendezvousEvent): Boolean;
    { Queues an envelope for the other peer. }
    procedure SendEnvelope(const APayload: UTF8String);
    { Interrupts whatever this thread is waiting on, so that Terminate is
      noticed now rather than whenever the rendezvous next says something.

      A machine that is merely reachable says nothing for hours, and the read
      it is sitting in has no deadline of its own. Without this the thread was
      asked to stop, waited on for a second and a half, and then abandoned to
      the end of the process - every time, and twice per session once ending
      one put both peers back under their own numbers. }
    procedure Cancel;
    function State(out AFailure: string): TRendezvousPresenceState;
  end;

implementation

const
  { How long a poll waits before the loop looks at its outbound queue again.
    Short enough that sending is prompt, long enough that an idle machine is
    not spinning. }
  POLL_MILLISECONDS = 500;

  { After a connection ends, before trying again. A machine that has just lost
    its network should not hammer the rendezvous while it comes back. }
  RECONNECT_MILLISECONDS = 5000;

constructor TRendezvousPresence.Create(const ABaseUrl, AIdentity: string;
  ARole: TRendezvousRole; const ACapabilities: string;
  ATransport: IRendezvousTransport; ASigner: IRendezvousSigner);
begin
  InitCriticalSection(FLock);
  FBaseUrl := ABaseUrl;
  FIdentity := AIdentity;
  FRole := ARole;
  FCapabilities := ACapabilities;
  FTransport := ATransport;
  FSigner := ASigner;
  FState := rpsConnecting;
  FreeOnTerminate := False;
  inherited Create(False);
end;

destructor TRendezvousPresence.Destroy;
begin
  inherited Destroy;
  DoneCriticalSection(FLock);
end;

procedure TRendezvousPresence.Publish(const AEvent: TRendezvousEvent);
begin
  EnterCriticalSection(FLock);
  try
    SetLength(FInbound, Length(FInbound) + 1);
    FInbound[High(FInbound)] := AEvent;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRendezvousPresence.SetState(AState: TRendezvousPresenceState;
  const AFailure: string);
begin
  EnterCriticalSection(FLock);
  try
    FState := AState;
    FLastFailure := AFailure;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRendezvousPresence.TakeOutbound(out APayload: UTF8String): Boolean;
var
  Index: Integer;
begin
  APayload := '';
  EnterCriticalSection(FLock);
  try
    Result := Length(FOutbound) > 0;
    if not Result then
      Exit;
    APayload := FOutbound[0];
    for Index := 1 to High(FOutbound) do
      FOutbound[Index - 1] := FOutbound[Index];
    SetLength(FOutbound, Length(FOutbound) - 1);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRendezvousPresence.NextEvent(out AEvent: TRendezvousEvent): Boolean;
var
  Index: Integer;
begin
  AEvent := Default(TRendezvousEvent);
  EnterCriticalSection(FLock);
  try
    Result := Length(FInbound) > 0;
    if not Result then
      Exit;
    AEvent := FInbound[0];
    for Index := 1 to High(FInbound) do
      FInbound[Index - 1] := FInbound[Index];
    SetLength(FInbound, Length(FInbound) - 1);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRendezvousPresence.SendEnvelope(const APayload: UTF8String);
begin
  EnterCriticalSection(FLock);
  try
    SetLength(FOutbound, Length(FOutbound) + 1);
    FOutbound[High(FOutbound)] := APayload;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRendezvousPresence.Cancel;
begin
  Terminate;
  FTransport.Cancel;
  EnterCriticalSection(FLock);
  try
    if Assigned(FClient) then
      FClient.CancelReceive;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRendezvousPresence.State(
  out AFailure: string): TRendezvousPresenceState;
begin
  EnterCriticalSection(FLock);
  try
    Result := FState;
    AFailure := FLastFailure;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRendezvousPresence.Execute;
var
  Client: TRendezvousClient;
  Event: TRendezvousEvent;
  Payload: UTF8String;
  Waited: Integer;
  Registered: Boolean;
  RegistrationDeadline: QWord;
begin
  Client := nil;
  try
    Client := TRendezvousClient.Create(FBaseUrl, FTransport, FSigner);
    EnterCriticalSection(FLock);
    try
      FClient := Client;
      if Terminated then Client.CancelReceive;
    finally
      LeaveCriticalSection(FLock);
    end;
    while not Terminated do
    begin
      SetState(rpsConnecting, '');
      if not Client.OpenSession(FIdentity, FRole, FCapabilities) then
      begin
        SetState(rpsWaiting, Client.LastError);
        { Slept in short steps so that stopping does not have to wait out the
          whole delay. }
        Waited := 0;
        while (not Terminated) and (Waited < RECONNECT_MILLISECONDS) do
        begin
          Sleep(200);
          Inc(Waited, 200);
        end;
        Continue;
      end;
      Registered := False;
      RegistrationDeadline := GetTickCount64 + 15000;

      while not Terminated do
      begin
        while TakeOutbound(Payload) do
          if not Client.SendEnvelope(Payload) then
          begin
            { A send that failed means the socket is gone; let the poll below
              discover it rather than deciding here. }
            Break;
          end;
        Event := Client.Poll(POLL_MILLISECONDS);
        case Event.Kind of
          rekRegistered:
            begin
              Registered := True;
              SetState(rpsAttached, '');
            end;
          rekError:
            begin
              Publish(Event);
              if not Registered then
              begin
                SetState(rpsWaiting, string(Event.Payload));
                Break;
              end;
            end;
          rekQuiet:
            ;
          rekClosed:
            begin
              SetState(rpsWaiting, string(Event.Payload));
              Break;
            end;
        else
          Publish(Event);
        end;
        if not Registered and (GetTickCount64 >= RegistrationDeadline) then
        begin
          SetState(rpsWaiting, 'Rendezvous registration was not confirmed');
          Break;
        end;
      end;
      Client.Close;
      Waited := 0;
      while not Terminated and (Waited < RECONNECT_MILLISECONDS) do
      begin
        Sleep(200);
        Inc(Waited, 200);
      end;
    end;
  except
    on E: Exception do
      SetState(rpsWaiting, E.ClassName + ': ' + E.Message);
  end;
  { Withdrawn before it is freed, so that a Cancel arriving at this moment
    finds nothing rather than a client that is going away. }
  EnterCriticalSection(FLock);
  try
    FClient := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
  Client.Free;
end;

end.
