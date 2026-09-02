program LogMergeTests;

{$mode objfpc}{$H+}

{ Putting two machines' logs into one order.

  The case that matters is taken from a real session. On 2 September 2026 the
  assisted machine recorded receiving a credential at 19:46:43.180 and the
  technician recorded sending it at 19:46:44.427 - the receipt written down
  1.247 seconds before the despatch, because the two clocks disagree by about
  that much. Merged by what is written on the lines, that file says the
  credential arrived before it was sent, which is worse than no file at all
  because it is believable. }

uses
  LetsAssistLogMerge,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function PositionOf(const AText, ANeedle: string): Integer;
begin
  Result := Pos(ANeedle, AText);
  Check(Result > 0, 'The merged log does not contain: ' + ANeedle);
end;

procedure RunTimestampParsing;
var
  When: TDateTime;
  Year: Word;
  Month: Word;
  Day: Word;
  Hour: Word;
  Minute: Word;
  Second: Word;
  Millisecond: Word;
begin
  Check(ParseLogTimestamp('2026-09-02 19:46:43.180 [INFO] something', When),
    'A well-formed log line was not parsed');
  DecodeDate(When, Year, Month, Day);
  DecodeTime(When, Hour, Minute, Second, Millisecond);
  Check((Year = 2026) and (Month = 9) and (Day = 2), 'The date was misread');
  Check((Hour = 19) and (Minute = 46) and (Second = 43) and
    (Millisecond = 180), 'The time was misread');

  { A continuation of the line above carries no time of its own. }
  Check(not ParseLogTimestamp('    ...continued', When),
    'A line without a timestamp was given one');
  Check(not ParseLogTimestamp('', When), 'An empty line was given a timestamp');
  Check(not ParseLogTimestamp('2026-09-02T19:46:43.180 wrong separator', When),
    'A line with the wrong separators was parsed');
  Check(not ParseLogTimestamp('2026-13-02 19:46:43.180 impossible', When),
    'A thirteenth month was accepted');
  WriteLn('Timestamp parsing: OK');
end;

procedure RunBatchHeader;
var
  Remainder: string;
  SentAt: TDateTime;
begin
  Check(ParseBatchSentAt('#at 2026-09-02 19:46:43.180'#10 +
    '2026-09-02 19:46:43.100 [INFO] first', SentAt, Remainder),
    'A batch header was not read');
  Check(Remainder = '2026-09-02 19:46:43.100 [INFO] first',
    'The header was not stripped from the batch: ' + Remainder);

  { A peer older than this leaves the header out, which is not an error: the
    merge then says it could not compare the clocks. }
  Check(not ParseBatchSentAt('2026-09-02 19:46:43.100 [INFO] first', SentAt,
    Remainder), 'A batch without a header was said to have one');
  Check(Remainder = '2026-09-02 19:46:43.100 [INFO] first',
    'A batch without a header was altered');

  { A header that is not a time is no header. }
  Check(not ParseBatchSentAt('#at not a time'#10'2026-09-02 19:46:43.100 x',
    SentAt, Remainder), 'A malformed header was accepted');
  Check(Pos('#at not a time', Remainder) > 0,
    'A malformed header was stripped anyway');
  WriteLn('Batch header: OK');
end;

procedure RunOffsetMeasurement;
var
  Received: TDateTime;
  Sent: TDateTime;
begin
  Check(ParseLogTimestamp('2026-09-02 19:46:43.180 x', Sent), 'sent');
  Check(ParseLogTimestamp('2026-09-02 19:46:44.430 x', Received), 'received');
  { The peer is 1.25 seconds behind, so its times need that much added. }
  Check(Abs(ObservedClockOffsetMs(Sent, Received) - 1250) <= 1,
    Format('The offset was measured as %d ms',
    [ObservedClockOffsetMs(Sent, Received)]));
  { And a peer ahead of this machine gives a negative one. }
  Check(ObservedClockOffsetMs(Received, Sent) < 0,
    'A peer ahead of this machine gave a positive offset');
  WriteLn('Offset measurement: OK');
end;

{ The session that prompted all of this. }
procedure RunEffectAfterCause;
var
  Assistant: array[0..1] of string;
  Assisted: array[0..0] of string;
  Merged: TMergedLogLines;
  Text: string;
begin
  Assistant[0] := '2026-09-02 19:46:44.427 [INFO] The session credential ' +
    'was sent, sealed for 395 901 108';
  Assistant[1] := '2026-09-02 19:46:47.353 [INFO] The assisted machine is ' +
    'on the private network';
  Assisted[0] := '2026-09-02 19:46:43.180 [INFO] A network credential ' +
    'arrived and opened';

  { Uncorrected, the receipt sorts before the despatch. That is the fault. }
  Merged := MergeLogs(Assistant, Assisted, 0);
  Text := FormatMergedLog(Merged);
  Check(PositionOf(Text, 'arrived and opened') <
    PositionOf(Text, 'credential was sent'),
    'The uncorrected merge did not reproduce the fault this exists to fix');

  { Corrected by the measured offset, cause comes first. }
  Merged := MergeLogs(Assistant, Assisted, 1250);
  Text := FormatMergedLog(Merged);
  Check(PositionOf(Text, 'credential was sent') <
    PositionOf(Text, 'arrived and opened'),
    'The credential still arrived before it was sent');
  Check(PositionOf(Text, 'arrived and opened') <
    PositionOf(Text, 'on the private network'),
    'The corrected order put the whole peer log at the end');

  { The head of the line is what the file is ordered by, so reading down it
    is reading forward in time. Only that time is shown: the offset is in the
    header and the machine's own file has every original, and a column that
    appeared on one machine's lines and not the other's made every line in
    the file start somewhere different. }
  Check(Pos('2026-09-02 19:46:44.430 [ASSISTED]  [INFO] A network credential',
    Text) > 0, 'The corrected line does not read cleanly: ' + Text);
  Check(Pos('[own ', Text) = 0, 'The line still carries a second time');
  Check(Pos('2026-09-02 19:46:44.427 [ASSISTANT] ', Text) > 0,
    'The assistant line lost its shape');
  WriteLn('Cause before effect: OK');
end;

{ Each machine's lines are already in order; the merge must not disturb them. }
procedure RunStability;
var
  Assistant: array[0..2] of string;
  Assisted: array[0..1] of string;
  Merged: TMergedLogLines;
  Text: string;
begin
  Assistant[0] := '2026-09-02 10:00:00.000 [INFO] a one';
  Assistant[1] := '2026-09-02 10:00:00.000 [INFO] a two';
  Assistant[2] := '2026-09-02 10:00:00.000 [INFO] a three';
  Assisted[0] := '2026-09-02 10:00:00.000 [INFO] b one';
  Assisted[1] := '2026-09-02 10:00:00.000 [INFO] b two';
  Merged := MergeLogs(Assistant, Assisted, 0);
  Text := FormatMergedLog(Merged);
  Check(PositionOf(Text, 'a one') < PositionOf(Text, 'a two'),
    'The assistant lines were reordered among themselves');
  Check(PositionOf(Text, 'a two') < PositionOf(Text, 'a three'),
    'The assistant lines were reordered among themselves');
  Check(PositionOf(Text, 'b one') < PositionOf(Text, 'b two'),
    'The assisted lines were reordered among themselves');
  { At the same moment, the technician's line comes first: a session reads as
    one machine doing something and the other answering. }
  Check(PositionOf(Text, 'a three') < PositionOf(Text, 'b one'),
    'An equal moment did not put the assistant first');
  WriteLn('Stable within each machine: OK');
end;

{ A line without a timestamp belongs to the line above it - a stack trace, a
  wrapped message - and must not be flung to the start of the file. }
procedure RunContinuationLines;
var
  Assistant: array[0..2] of string;
  Assisted: array[0..0] of string;
  Merged: TMergedLogLines;
  Text: string;
begin
  Assistant[0] := '2026-09-02 10:00:00.000 [ERROR] something failed';
  Assistant[1] := '    at the second line of the same message';
  Assistant[2] := '2026-09-02 10:00:05.000 [INFO] and life went on';
  Assisted[0] := '2026-09-02 10:00:01.000 [INFO] meanwhile';
  Merged := MergeLogs(Assistant, Assisted, 0);
  Text := FormatMergedLog(Merged);
  Check(PositionOf(Text, 'something failed') <
    PositionOf(Text, 'at the second line'),
    'A continuation line was separated from its own message');
  Check(PositionOf(Text, 'at the second line') < PositionOf(Text, 'meanwhile'),
    'A continuation line was placed after a later line from the other peer');
  Check(PositionOf(Text, 'meanwhile') < PositionOf(Text, 'and life went on'),
    'The order after a continuation line was lost');
  WriteLn('Continuation lines stay with their message: OK');
end;

{ The header is what stops a reader trusting an order that was computed. }
procedure RunHeader;
var
  Text: string;
begin
  Text := MergedLogHeader(1250, True, 40, 12);
  Check(Pos('1250 ms', Text) > 0, 'The header does not state the offset');
  Check(Pos('40', Text) > 0, 'The header does not count the assistant lines');
  Check(Pos('12', Text) > 0, 'The header does not count the assisted lines');

  Text := MergedLogHeader(0, False, 40, 12);
  Check(Pos('could not be compared', Text) > 0,
    'An unmeasured offset was not admitted to');
  Check(Pos('before its cause', Text) > 0,
    'An unmeasured offset did not warn what that costs');
  WriteLn('Header states what was done: OK');
end;

{ One machine and nothing from the other is the ordinary case for a session
  that failed before the peer could send anything. }
procedure RunOneSidedMerge;
var
  Assistant: array[0..0] of string;
  Nothing: array of string;
  Merged: TMergedLogLines;
begin
  Assistant[0] := '2026-09-02 10:00:00.000 [INFO] alone';
  Nothing := nil;
  Merged := MergeLogs(Assistant, Nothing, 0);
  Check(Length(Merged) = 1, 'A one-sided merge lost the line it had');
  Check(Pos('[ASSISTANT]', FormatMergedLog(Merged)) > 0,
    'A one-sided merge lost its tag');
  Merged := MergeLogs(Nothing, Nothing, 0);
  Check(Length(Merged) = 0, 'An empty merge invented a line');
  Check(FormatMergedLog(Merged) = '', 'An empty merge produced text');
  WriteLn('One-sided and empty merges: OK');
end;

begin
  try
    RunTimestampParsing;
    RunBatchHeader;
    RunOffsetMeasurement;
    RunEffectAfterCause;
    RunStability;
    RunContinuationLines;
    RunHeader;
    RunOneSidedMerge;
    WriteLn('LetsAssist log merge tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
