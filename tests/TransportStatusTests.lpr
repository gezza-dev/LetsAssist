program TransportStatusTests;

{$mode objfpc}{$H+}

{ Telling the end of a session apart from a fault.

  Small, and the reason it is tested is not. When a session ends, the peer's
  shutdown and this machine's next video send race each other, and when the
  shutdown wins, MsQuic refuses the send with ABORTED. That refusal was being
  read as a video fault: the application wrote two ERROR lines, recorded
  `Screen video failed` as the reason for an ordinary disconnection, and did
  so twenty-two milliseconds before `Peer initiated shutdown` arrived to say
  what had really happened.

  The cost of getting this wrong is not a broken session - the session was
  ending either way - it is a log that lies about why. That log was believed
  three times: once when the same lines were blamed on a machine being busy,
  once when they were blamed on the video encoder, and once more before
  anybody read the status code. }

uses
  MsQuicTypes,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure RunEndingsAreNotFaults;
begin
  { The one that was actually seen, twice, on 3 September 2026. }
  Check(QuicStatusMeansStreamIsGone(QUIC_STATUS_ABORTED),
    'An aborted stream was not recognised as a session ending');

  { The two other ways a send is told there is no connection left under it.
    An idle timeout and a connection timeout end a session as completely as a
    peer's shutdown does, and neither is a fault of the video. }
  Check(QuicStatusMeansStreamIsGone(QUIC_STATUS_CONNECTION_IDLE),
    'An idle connection was not recognised as a session ending');
  Check(QuicStatusMeansStreamIsGone(QUIC_STATUS_CONNECTION_TIMEOUT),
    'A timed-out connection was not recognised as a session ending');
end;

procedure RunFaultsAreStillFaults;
begin
  { The direction that matters more. A classification that is too generous
    turns every real failure into a quiet session ending, which is the same
    defect over again with the log silent instead of wrong. }
  Check(not QuicStatusMeansStreamIsGone(QUIC_STATUS_INTERNAL_ERROR),
    'An internal error was excused as a session ending');
  Check(not QuicStatusMeansStreamIsGone($80410005),
    'An unrecognised failure was excused as a session ending');
  Check(not QuicStatusMeansStreamIsGone($80004005),
    'A general failure was excused as a session ending');
end;

procedure RunSuccessIsNeverAnEnding;
begin
  { Asked before anything else in the implementation, and checked here for the
    same reason: a send that succeeded, or one MsQuic has taken and will
    complete later, must never be read as the stream having gone. PENDING is
    the ordinary answer on a healthy connection under load. }
  Check(not QuicStatusMeansStreamIsGone(QUIC_STATUS_SUCCESS),
    'A successful send was read as a session ending');
  Check(not QuicStatusMeansStreamIsGone(QUIC_STATUS_PENDING),
    'A pending send was read as a session ending');
end;

procedure RunAgreesWithFailure;
begin
  { The two helpers have to agree: everything this calls an ending is a
    failure, and nothing it calls an ending is a success. }
  Check(QuicFailed(QUIC_STATUS_ABORTED),
    'ABORTED was not read as a failed status');
  Check(QuicSucceeded(QUIC_STATUS_SUCCESS),
    'SUCCESS was not read as a successful status');
  Check(QuicSucceeded(QUIC_STATUS_PENDING),
    'PENDING was not read as a successful status');
end;

begin
  try
    RunEndingsAreNotFaults;
    RunFaultsAreStillFaults;
    RunSuccessIsNeverAnEnding;
    RunAgreesWithFailure;
    WriteLn('Session endings told from faults: OK');
    WriteLn('LetsAssist transport status tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
