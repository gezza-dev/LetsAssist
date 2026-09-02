unit LetsAssistOverlayNetwork;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  LetsAssistNetBirdBridge,
  SysUtils;

{ Joining the private network, off the user interface thread, and lending
  MsQuic a socket it can reach the other peer through.

  Two things here are worth stating plainly, because both shaped the design.

  The first is that joining takes seconds, not milliseconds: an enrolment
  talks to the management server, exchanges keys with the signal server, and
  only then is an address assigned. None of that can happen on the thread that
  draws the window, so the join runs in the background and is collected from
  the timer, exactly as the rendezvous identity is.

  The second is that MsQuic cannot be handed a socket it did not open. Its
  public interface in 2.5.8 offers no pluggable datapath, and NetBird in
  userspace mode - which is what avoids a TUN device and administrator rights
  - has no operating-system interface for anything else to bind to. So the
  overlay is put in front of MsQuic instead of underneath it: a socket on the
  loopback interface, which MsQuic talks to as if it were the peer, joined
  inside the Go library to a socket on the overlay, which is the peer. The
  cost is one copy of each datagram in a Go routine that does nothing else;
  the gain is that nothing above the transport has to know the overlay exists.

  A machine that cannot join is not a broken machine. Everything here reports
  failure as a value, and the caller falls back to the local network. }

const
  { Where an assisted machine can be found on the overlay. Fixed rather than
    negotiated: the address is what varies between peers, and one less thing
    to agree on is one less thing to get wrong. }
  OVERLAY_QUIC_PORT = 45820;
  { Long enough for a first enrolment against the management server, short
    enough that a session which ends mid-join does not hold the window. }
  OVERLAY_JOIN_TIMEOUT_SECONDS = 25;

type
  TOverlayState = (
    { Nothing has been asked for. }
    ovsIdle,
    ovsJoining,
    ovsJoined,
    { The reason is in the failure text, and the caller uses the local
      network. }
    ovsFailed
  );

  { One join, and then it stops. Its outcome is read by whoever started it,
    whenever that suits them; nothing is called back on another thread. }
  TOverlayJoinTask = class(TThread)
  private
    FAddress: string;
    FBridge: TLetsAssistNetBirdBridge;
    FConfigPath: string;
    FDeviceName: string;
    FFailure: string;
    FLock: TRTLCriticalSection;
    FManagementUrl: string;
    FSetupKey: string;
    FState: TOverlayState;
    FStatePath: string;
    procedure Conclude(AState: TOverlayState; const AAddress, AFailure: string);
  protected
    procedure Execute; override;
  public
    { The bridge is borrowed, not owned: the relay outlives the join. }
    constructor Create(ABridge: TLetsAssistNetBirdBridge;
      const ADeviceName, ASetupKey, AManagementUrl, AConfigPath,
      AStatePath: string);
    destructor Destroy; override;
    function Outcome(out AAddress, AFailure: string): TOverlayState;
  end;

  TOverlayNetwork = class
  private
    FAddress: string;
    FBridge: TLetsAssistNetBirdBridge;
    FFailure: string;
    FRelayPort: Integer;
    FRelayRunning: Boolean;
    FState: TOverlayState;
    FTask: TOverlayJoinTask;
  public
    { Raises when the library is missing, which is a LetsAssist that works on
      the local network and nowhere else - not a broken one. }
    constructor Create(const ALibraryPath: string);
    destructor Destroy; override;
    { Starts the join and returns at once.

      AConfigPath is what makes the enrolment persistent. The technician's
      machine sets it, so that its peer survives a restart and a session costs
      no further use of the setup key; the assisted machine leaves it empty,
      so that its peer is gone the moment the session is. }
    procedure Join(const ADeviceName, ASetupKey, AManagementUrl, AConfigPath,
      AStatePath: string);
    { Collects the background join, if it has finished. Safe to call on every
      timer tick. }
    function Poll: TOverlayState;
    { The technician's end: the peer is known, and where its own MsQuic calls
      from is learned. Reports the loopback port MsQuic must dial. }
    function DialThrough(const APeerAddress: string; APeerPort: Integer;
      out ALocalPort: Integer): Boolean;
    { The assisted end: its own listener is known, and who reaches it over the
      overlay is learned. }
    function ListenThrough(ALocalPort: Integer): Boolean;
    { What the relay has carried, which is the only way to tell a silent
      overlay from a silent MsQuic. }
    function RelayStats: string;
    { How the peers are being reached: directly, or through NetBird's relay.

      Worth asking separately, because nothing else in the application can
      answer it. The loopback relay in front of MsQuic is there either way,
      and its counters say only that datagrams crossed - not what carried
      them between the two machines. }
    function PeerPaths: string;
    procedure Leave;
    property Address: string read FAddress;
    property Failure: string read FFailure;
    property State: TOverlayState read FState;
  end;

{ The address this peer was given, out of the bridge's status line. Empty
  when the line carries none yet, which is the ordinary state for the first
  seconds after a join. }
function OverlayAddressFromStatus(const AStatus: string): string;

{ Whether a private network being held for a session that has not arrived
  should be taken down.

  Three things have to hold at once and each has a way of going wrong. A
  deadline of zero means nothing is being waited for, and reading it as a
  moment long past would take down the network of every session there has
  ever been. A session already under way is not waiting for anything. And the
  deadline has to have actually passed. }
function OverlayHasBeenIdleTooLong(AIdleDeadlineTick, ANowTick: QWord;
  ASessionUnderway: Boolean): Boolean;

implementation

function OverlayAddressFromStatus(const AStatus: string): string;
var
  Marker: Integer;
  Tail: string;
  Stop: Integer;
begin
  Result := '';
  Marker := Pos('ip=', AStatus);
  if Marker = 0 then
    Exit;
  Tail := Copy(AStatus, Marker + 3, Length(AStatus));
  { The status line is a sequence of name=value pairs separated by spaces, and
    the address itself is sometimes written with the prefix length it was
    given - 100.72.0.5/16 - which is not something a socket can be told to
    connect to. Both are cut here. }
  Stop := 1;
  while (Stop <= Length(Tail)) and not (Tail[Stop] in [' ', '/']) do
    Inc(Stop);
  Result := Copy(Tail, 1, Stop - 1);
  if Result = '<nil>' then
    Result := '';
end;

function OverlayHasBeenIdleTooLong(AIdleDeadlineTick, ANowTick: QWord;
  ASessionUnderway: Boolean): Boolean;
begin
  Result := (AIdleDeadlineTick > 0) and not ASessionUnderway and
    (ANowTick >= AIdleDeadlineTick);
end;

constructor TOverlayJoinTask.Create(ABridge: TLetsAssistNetBirdBridge;
  const ADeviceName, ASetupKey, AManagementUrl, AConfigPath,
  AStatePath: string);
begin
  InitCriticalSection(FLock);
  FBridge := ABridge;
  FDeviceName := ADeviceName;
  FSetupKey := ASetupKey;
  FManagementUrl := AManagementUrl;
  FConfigPath := AConfigPath;
  FStatePath := AStatePath;
  FState := ovsJoining;
  FreeOnTerminate := False;
  inherited Create(False);
end;

destructor TOverlayJoinTask.Destroy;
begin
  inherited Destroy;
  DoneCriticalSection(FLock);
end;

procedure TOverlayJoinTask.Conclude(AState: TOverlayState;
  const AAddress, AFailure: string);
begin
  EnterCriticalSection(FLock);
  try
    FState := AState;
    FAddress := AAddress;
    FFailure := AFailure;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TOverlayJoinTask.Execute;
var
  Address: string;
  Attempt: Integer;
  Answer: TNetBirdResult;
begin
  try
    Answer := FBridge.Open(FDeviceName, FSetupKey, FManagementUrl,
      FConfigPath, FStatePath);
    if Answer <> nbrOk then
    begin
      Conclude(ovsFailed, '', NetBirdResultName(Answer) + ': ' +
        FBridge.LastError);
      Exit;
    end;
    Answer := FBridge.Start(OVERLAY_JOIN_TIMEOUT_SECONDS);
    if Answer <> nbrOk then
    begin
      Conclude(ovsFailed, '', NetBirdResultName(Answer) + ': ' +
        FBridge.LastError);
      Exit;
    end;
    { The address is not there the instant Start returns. }
    Address := '';
    for Attempt := 1 to 40 do
    begin
      Address := OverlayAddressFromStatus(FBridge.Status);
      if (Address <> '') or Terminated then
        Break;
      Sleep(250);
    end;
    if Address = '' then
      Conclude(ovsFailed, '', 'the peer joined but was given no address')
    else
      Conclude(ovsJoined, Address, '');
  except
    on E: Exception do
      Conclude(ovsFailed, '', E.ClassName + ': ' + E.Message);
  end;
end;

function TOverlayJoinTask.Outcome(out AAddress, AFailure: string):
  TOverlayState;
begin
  EnterCriticalSection(FLock);
  try
    Result := FState;
    AAddress := FAddress;
    AFailure := FFailure;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TOverlayNetwork.Create(const ALibraryPath: string);
begin
  inherited Create;
  FBridge := TLetsAssistNetBirdBridge.Create(ALibraryPath);
  FState := ovsIdle;
end;

destructor TOverlayNetwork.Destroy;
begin
  Leave;
  FreeAndNil(FBridge);
  inherited Destroy;
end;

procedure TOverlayNetwork.Join(const ADeviceName, ASetupKey, AManagementUrl,
  AConfigPath, AStatePath: string);
begin
  if Assigned(FTask) then
    Exit;
  FAddress := '';
  FFailure := '';
  FState := ovsJoining;
  FTask := TOverlayJoinTask.Create(FBridge, ADeviceName, ASetupKey,
    AManagementUrl, AConfigPath, AStatePath);
end;

function TOverlayNetwork.Poll: TOverlayState;
var
  Given: string;
  Reason: string;
begin
  Result := FState;
  if not Assigned(FTask) then
    Exit;
  if FTask.Outcome(Given, Reason) = ovsJoining then
    Exit;
  { Finished, so it is taken down before anything else touches the bridge. }
  FTask.WaitFor;
  FState := FTask.Outcome(Given, Reason);
  FAddress := Given;
  FFailure := Reason;
  FreeAndNil(FTask);
  Result := FState;
end;

function TOverlayNetwork.DialThrough(const APeerAddress: string;
  APeerPort: Integer; out ALocalPort: Integer): Boolean;
begin
  ALocalPort := 0;
  Result := False;
  if (FState <> ovsJoined) or FRelayRunning then
    Exit;
  { The loopback port is chosen by the system and reported back; the overlay
    socket takes any port, because this end does the finding. }
  Result := FBridge.RelayStart('127.0.0.1:0', '', ':0',
    Format('%s:%d', [APeerAddress, APeerPort]), ALocalPort) = nbrOk;
  if not Result then
    FFailure := FBridge.LastError
  else
  begin
    FRelayRunning := True;
    FRelayPort := ALocalPort;
  end;
end;

function TOverlayNetwork.ListenThrough(ALocalPort: Integer): Boolean;
var
  Bound: Integer;
begin
  Result := False;
  if (FState <> ovsJoined) or FRelayRunning then
    Exit;
  { This end must be findable, so its overlay socket takes the agreed port,
    and it delivers to its own listener rather than learning where to. }
  Result := FBridge.RelayStart('127.0.0.1:0',
    Format('127.0.0.1:%d', [ALocalPort]),
    Format(':%d', [OVERLAY_QUIC_PORT]), '', Bound) = nbrOk;
  if not Result then
    FFailure := FBridge.LastError
  else
  begin
    FRelayRunning := True;
    FRelayPort := Bound;
  end;
end;

function TOverlayNetwork.RelayStats: string;
begin
  Result := '';
  if FRelayRunning then
    Result := FBridge.RelayStats;
end;

function TOverlayNetwork.PeerPaths: string;
begin
  Result := '';
  if FState = ovsJoined then
    Result := FBridge.Peers;
end;

procedure TOverlayNetwork.Leave;
begin
  if Assigned(FTask) then
  begin
    { Waited for rather than abandoned. The join holds the bridge, and freeing
      the bridge under a running join is the one way this can crash rather
      than fail. The wait is bounded by the join's own timeout. }
    FTask.Terminate;
    FTask.WaitFor;
    FreeAndNil(FTask);
  end;
  if FRelayRunning then
  begin
    FBridge.RelayStop;
    FRelayRunning := False;
    FRelayPort := 0;
  end;
  if FState = ovsJoined then
    FBridge.Stop(10);
  FState := ovsIdle;
  FAddress := '';
end;

end.
