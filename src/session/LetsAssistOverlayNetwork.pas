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
  { How often the background sampler asks the bridge which way the peers are
    being reached.

    Two seconds against what it costs and what it buys: the reading the
    session's closing line uses is never more than that far behind the end of
    the session, and a path that changes is noticed within it. }
  OVERLAY_PATH_SAMPLE_INTERVAL_MS = 2000;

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

  { Asks the bridge which way the peers are being reached, over and over, so
    that nobody else has to wait for the answer.

    It exists because of what that question costs. `Status` reaches into the
    embedded client and takes its locks, and the first call after a join is
    far slower than the rest: in the sessions of 2 September it blocked its
    caller for 312 and 314 ms, and on 3 September for 1413 and 1390 ms on the
    two machines at once. Its caller was the user interface thread, which
    means the application stopped drawing for that long - and those figures
    were, every time, the largest interface stall in the whole session.

    So the wait is moved here and the interface reads what this last found,
    which costs a lock and a string copy. A reading a couple of seconds old
    is not a worse answer to this question: a path that changes changes over
    seconds, and the log line is written when the description changes rather
    than when the counters do. }
  TOverlayPathSampler = class(TThread)
  private
    FBridge: TLetsAssistNetBirdBridge;
    FIntervalMs: Cardinal;
    FLock: TRTLCriticalSection;
    FPaths: string;
    FTaken: TDateTime;
  protected
    procedure Execute; override;
  public
    { The bridge is borrowed, not owned. }
    constructor Create(ABridge: TLetsAssistNetBirdBridge;
      AIntervalMs: Cardinal);
    destructor Destroy; override;
    { The last reading, and when it was taken. False before there has been
      one, which is the first couple of seconds of every session. }
    function Latest(out APaths: string; out ATaken: TDateTime): Boolean;
  end;

  TOverlayNetwork = class
  private
    FAddress: string;
    FBridge: TLetsAssistNetBirdBridge;
    FFailure: string;
    FRelayPort: Integer;
    FRelayRunning: Boolean;
    FSampler: TOverlayPathSampler;
    FState: TOverlayState;
    FTask: TOverlayJoinTask;
  public
    { Raises when the library is missing, which is a LetsAssist that works on
      the local network and nowhere else - not a broken one. }
    constructor Create(const ALibraryPath: string); virtual;
    destructor Destroy; override;
    { Starts the join and returns at once.

      AConfigPath is what makes the enrolment persistent. The technician's
      machine sets it, so that its peer survives a restart and a session costs
      no further use of the setup key; the assisted machine leaves it empty,
      so that its peer is gone the moment the session is. }
    procedure Join(const ADeviceName, ASetupKey, AManagementUrl, AConfigPath,
      AStatePath: string); virtual;
    { Collects the background join, if it has finished. Safe to call on every
      timer tick. }
    function Poll: TOverlayState; virtual;
    { The technician's end: the peer is known, and where its own MsQuic calls
      from is learned. Reports the loopback port MsQuic must dial. }
    function DialThrough(const APeerAddress: string; APeerPort: Integer;
      out ALocalPort: Integer): Boolean; virtual;
    { The assisted end: its own listener is known, and who reaches it over the
      overlay is learned. }
    function ListenThrough(ALocalPort: Integer): Boolean; virtual;
    { What the relay has carried, which is the only way to tell a silent
      overlay from a silent MsQuic. }
    function RelayStats: string; virtual;
    { How the peers are being reached: directly, or through NetBird's relay.

      Worth asking separately, because nothing else in the application can
      answer it. The loopback relay in front of MsQuic is there either way,
      and its counters say only that datagrams crossed - not what carried
      them between the two machines.

      Answered from the last background reading rather than by asking now,
      and ATaken says how old it is. Never blocks, which is the point: the
      call this replaces was the longest stall the interface had. }
    function PeerPaths(out ATaken: TDateTime): string; virtual;
    procedure Leave;
    function GetAddress: string; virtual;
    property Address: string read GetAddress;
    property Failure: string read FFailure;
    function GetState: TOverlayState; virtual;
    property State: TOverlayState read GetState;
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

{ Whether one peer's path line describes a path that has settled on
  something.

  Asking is necessary because two of these lines look like an answer and are
  not, and both were written into the log as though they were.

  NetBird brings a peer up over its relay and moves it to a direct path once
  the hole punch succeeds. A line read at the moment the session became ready
  therefore said `path=relayed` about a session that spent its whole life
  direct - and that was the only `path=relayed` this project had ever seen,
  which made it look as though the relay fallback had been exercised when it
  had not.

  At the other end a peer whose far side has already gone is reported as
  `Connecting` with its byte counters back at zero, which reads as a session
  that carried nothing at all.

  Both are recognisable by the same absence: ICE has produced no candidate
  pair, so the line carries `candidates=none`. A settled path always names
  what it settled on - `host/host`, `srflx/prflx`, `relay/relay` - and a
  settled peer is `Connected`. }
function OverlayPathHasSettled(const APathLine: string): Boolean;

function OverlayPeerPathReady(const APaths, APeerAddress: string;
  out ADescription: string): Boolean;

{ The same question of a whole report, which carries one line per peer.

  False when there is no peer in it at all: nothing has settled, because
  nothing is there. }
function OverlayPathsHaveSettled(const APaths: string): Boolean;

{ The part of a report that describes the path, with everything that merely
  counts or measures taken out.

  For deciding whether the path has changed, and for nothing else - the line
  written to the log is always the whole one.

  Needed because the obvious comparison is wrong in a way that only a real
  session shows. A path line carries `tx=` and `rx=`, which climb with every
  frame, and `latency-ms=`, which wanders; comparing whole lines therefore
  reports a change every time it looks. In the first session to do so that
  came to forty-two identical `path changed` lines, one seventh of the merged
  log, describing a path that never changed at all.

  What is left is what would actually mean something had changed: the peer,
  its connection status, direct or relayed, the ICE candidates, and the relay
  address together with which of the two things it is. }
function OverlayPathsDescription(const APaths: string): string;

function OverlayPeerConnectionLabel(const APaths, APeerAddress: string): string;

implementation

function OverlayPeerConnectionLabel(const APaths, APeerAddress: string): string;
var Lines, Fields: TStringList; Line: string;
begin
  Result := 'Unknown';
  if APeerAddress = '' then Exit;
  Lines := TStringList.Create; Fields := TStringList.Create;
  try
    Lines.Text := APaths;
    Fields.Delimiter := ' '; Fields.StrictDelimiter := True;
    for Line in Lines do begin
      Fields.DelimitedText := Trim(Line);
      if Fields.Values['ip'] <> APeerAddress then Continue;
      case Fields.Values['status'] of
        'Connecting': Result := 'Connecting';
        'Idle': Result := 'Disconnected';
        'Connected': case Fields.Values['path'] of
          'direct': Result := 'Direct';
          'relayed': Result := 'Relayed';
        end;
      end;
      Exit;
    end;
  finally Fields.Free; Lines.Free; end;
end;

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

function OverlayPeerPathReady(const APaths, APeerAddress: string;
  out ADescription: string): Boolean;
var Lines, Fields: TStringList; Line: string;
begin
  Result := False;
  ADescription := 'peer not reported';
  if APeerAddress = '' then Exit;
  Lines := TStringList.Create; Fields := TStringList.Create;
  try
    Lines.Text := APaths;
    Fields.Delimiter := ' '; Fields.StrictDelimiter := True;
    for Line in Lines do
    begin
      Fields.DelimitedText := Trim(Line);
      if Fields.Values['ip'] <> APeerAddress then Continue;
      ADescription := OverlayPathsDescription(Line);
      { A WebSocket relay has no ICE candidate pair. Check its own address,
        not candidates=none and not the state of an unrelated old peer. }
      Result := (Fields.Values['status'] = 'Connected') and
        (Fields.Values['path'] = 'relayed') and
        (Fields.Values['via'] <> '') and (Fields.Values['via'] <> 'none');
      Exit;
    end;
  finally Fields.Free; Lines.Free; end;
end;

function OverlayPathHasSettled(const APathLine: string): Boolean;
begin
  { `Connecting` does not contain `Connected`, so the two are told apart by
    the search alone. }
  Result := (Pos('status=Connected', APathLine) > 0) and
    (Pos('candidates=none', APathLine) = 0);
end;

function OverlayPathsHaveSettled(const APaths: string): Boolean;
var
  Line: string;
  Lines: TStringList;
  Seen: Boolean;
begin
  Result := False;
  Seen := False;
  Lines := TStringList.Create;
  try
    Lines.Text := APaths;
    for Line in Lines do
    begin
      if Trim(Line) = '' then
        Continue;
      Seen := True;
      { Every peer, not the first: a session runs over one path and a report
        in which one of them is still coming up has not settled. }
      if not OverlayPathHasSettled(Line) then
        Exit;
    end;
  finally
    Lines.Free;
  end;
  Result := Seen;
end;

function OverlayPathsDescription(const APaths: string): string;
const
  { Everything that changes while the path stays the same. A field is named
    here rather than the ones to keep being named, because a field added to
    the bridge's line later is far more likely to describe the path than to
    count something: forgetting to list a new counter produces noise, which
    is visible, and forgetting to keep a new description would hide a change,
    which is not. }
  Counted: array[0..2] of string = ('tx=', 'rx=', 'latency-ms=');
var
  Field: string;
  Fields: TStringList;
  Index: Integer;
  Kept: TStringList;
  Line: string;
  Lines: TStringList;
  Skip: Boolean;
begin
  Result := '';
  Lines := TStringList.Create;
  Fields := TStringList.Create;
  Kept := TStringList.Create;
  try
    Lines.Text := APaths;
    for Line in Lines do
    begin
      if Trim(Line) = '' then
        Continue;
      Fields.Delimiter := ' ';
      Fields.StrictDelimiter := True;
      Fields.DelimitedText := Trim(Line);
      Kept.Clear;
      for Field in Fields do
      begin
        if Field = '' then
          Continue;
        Skip := False;
        for Index := Low(Counted) to High(Counted) do
          if Copy(Field, 1, Length(Counted[Index])) = Counted[Index] then
          begin
            Skip := True;
            Break;
          end;
        if not Skip then
          Kept.Add(Field);
      end;
      if Result <> '' then
        Result := Result + LineEnding;
      Kept.Delimiter := ' ';
      Kept.StrictDelimiter := True;
      Result := Result + Kept.DelimitedText;
    end;
  finally
    Kept.Free;
    Fields.Free;
    Lines.Free;
  end;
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

constructor TOverlayPathSampler.Create(ABridge: TLetsAssistNetBirdBridge;
  AIntervalMs: Cardinal);
begin
  InitCriticalSection(FLock);
  FBridge := ABridge;
  FIntervalMs := AIntervalMs;
  FreeOnTerminate := False;
  inherited Create(False);
end;

destructor TOverlayPathSampler.Destroy;
begin
  inherited Destroy;
  DoneCriticalSection(FLock);
end;

procedure TOverlayPathSampler.Execute;
var
  Reading: string;
  Waited: Cardinal;
begin
  while not Terminated do
  begin
    try
      Reading := FBridge.Peers;
      EnterCriticalSection(FLock);
      try
        FPaths := Reading;
        FTaken := Now;
      finally
        LeaveCriticalSection(FLock);
      end;
    except
      { A reading that failed leaves the previous one standing. There is
        nobody here to tell, and the alternative - letting the exception out
        of a thread nobody waits on - takes the process down over a
        diagnostic. }
      on E: Exception do
        ;
    end;
    { Slept in slices so that the end of a session does not wait out a whole
      interval. }
    Waited := 0;
    while (not Terminated) and (Waited < FIntervalMs) do
    begin
      Sleep(50);
      Inc(Waited, 50);
    end;
  end;
end;

function TOverlayPathSampler.Latest(out APaths: string;
  out ATaken: TDateTime): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    APaths := FPaths;
    ATaken := FTaken;
    Result := FTaken > 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TOverlayNetwork.GetAddress:string;
begin Result:=FAddress;end;

function TOverlayNetwork.GetState: TOverlayState;
begin Result := FState; end;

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
  { Started here, and only on a join that succeeded: there is no path to a
    peer until there is a peer, and starting it beside the join would have it
    asking the bridge questions while the join still holds it. }
  if (FState = ovsJoined) and not Assigned(FSampler) then
    FSampler := TOverlayPathSampler.Create(FBridge,
      OVERLAY_PATH_SAMPLE_INTERVAL_MS);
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

function TOverlayNetwork.PeerPaths(out ATaken: TDateTime): string;
begin
  Result := '';
  ATaken := 0;
  if Assigned(FSampler) then
    FSampler.Latest(Result, ATaken);
end;

procedure TOverlayNetwork.Leave;
begin
  { First of all, and before the client it is asking is stopped. A reading
    taken against a client on its way down is the one thing this thread must
    not be doing. }
  if Assigned(FSampler) then
  begin
    FSampler.Terminate;
    FSampler.WaitFor;
    FreeAndNil(FSampler);
  end;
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
