program HeartbeatTests;

{$mode objfpc}{$H+}

uses
  LetsAssistHeartbeat,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

var
  Tracker: THeartbeatTracker;
begin
  Tracker := THeartbeatTracker.Create;
  try
    Check(not Tracker.Pending, 'New heartbeat tracker is pending');
    Check(Tracker.StartPing(42, 1000), 'Initial PING was rejected');
    Check(Tracker.Pending, 'Initial PING was not tracked');
    Check(not Tracker.StartPing(43, 2000),
      'Second PING replaced an outstanding heartbeat');
    Check(not Tracker.AcceptPong(43), 'Wrong PONG nonce was accepted');
    Check(Tracker.Pending, 'Wrong PONG cleared the pending heartbeat');
    Check(not Tracker.HasTimedOut(15999),
      'Heartbeat timed out before its deadline');
    Check(Tracker.HasTimedOut(16000),
      'Heartbeat did not time out at its deadline');
    Check(Tracker.AcceptPong(42), 'Matching PONG nonce was rejected');
    Check(not Tracker.Pending, 'Matching PONG did not clear the heartbeat');
    Check(not Tracker.HasTimedOut(High(QWord)),
      'Cleared heartbeat remained timed out');
  finally
    Tracker.Free;
  end;
  WriteLn('LetsAssist heartbeat tracker tests: OK');
end.
