unit LetsAssistHeartbeat;

{$mode objfpc}{$H+}

interface

const
  LETSASSIST_HEARTBEAT_INTERVAL_MS: QWord = 5000;
  LETSASSIST_HEARTBEAT_RESPONSE_TIMEOUT_MS: QWord = 15000;

type
  THeartbeatTracker = class
  private
    FDeadlineTick: QWord;
    FNonce: QWord;
    FPending: Boolean;
  public
    function AcceptPong(ANonce: QWord): Boolean;
    function HasTimedOut(ANowTick: QWord): Boolean;
    function StartPing(ANonce, ANowTick: QWord): Boolean;
    procedure Reset;
    function Pending: Boolean;
  end;

implementation

function THeartbeatTracker.AcceptPong(ANonce: QWord): Boolean;
begin
  Result := FPending and (ANonce = FNonce);
  if Result then
    Reset;
end;

function THeartbeatTracker.HasTimedOut(ANowTick: QWord): Boolean;
begin
  Result := FPending and (ANowTick >= FDeadlineTick);
end;

function THeartbeatTracker.StartPing(ANonce, ANowTick: QWord): Boolean;
begin
  Result := not FPending;
  if not Result then
    Exit;
  FNonce := ANonce;
  FDeadlineTick := ANowTick + LETSASSIST_HEARTBEAT_RESPONSE_TIMEOUT_MS;
  FPending := True;
end;

procedure THeartbeatTracker.Reset;
begin
  FDeadlineTick := 0;
  FNonce := 0;
  FPending := False;
end;

function THeartbeatTracker.Pending: Boolean;
begin
  Result := FPending;
end;

end.
