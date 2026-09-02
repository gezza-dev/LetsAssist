unit LetsAssistLogMerge;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils;

{ Putting two machines' logs into one file, in the order things happened.

  The order is the whole difficulty, and it is not the order the timestamps
  give. Two machines keep two clocks and nobody synchronises them: in the
  0.3.155 session the assisted machine recorded receiving a credential 1.25
  seconds before the technician recorded sending it. Sorted by what is written
  on them, those two lines put the effect before the cause - which in a
  diagnostic file is worse than having no file, because it is believable.

  So a line's own timestamp is never changed and never used for ordering.
  What orders it is that timestamp plus a measured offset, and the offset is
  measured from the batches themselves: each carries the moment its sender let
  it go, and the difference from the moment it arrived is the offset plus one
  trip's latency. Taking the smallest difference seen across a session is the
  oldest trick there is for separating the two, and it is enough here - the
  latency is milliseconds and the thing being corrected is seconds.

  What is written is what each machine wrote, tagged with which machine wrote
  it. A reader who distrusts the ordering can still read either machine's
  lines in its own words and its own time. }

const
  { The moment a batch left its sender, as the first line of the batch. Not a
    log line: it is stripped before anything is written down. }
  LOG_BATCH_TIME_PREFIX = '#at ';
  LOG_TIMESTAMP_FORMAT = 'yyyy-mm-dd hh:nn:ss.zzz';
  { What a timestamp occupies at the head of a line. }
  LOG_TIMESTAMP_LENGTH = 23;

type
  TLogOrigin = (
    loAssistant,
    loAssisted
  );

  { One line, with what is needed to place it. }
  TMergedLogLine = record
    { Exactly as the machine that wrote it wrote it. }
    Text: string;
    { Its own clock, unaltered. Zero when the line carries no timestamp - a
      continuation of the line above it. }
    Written: TDateTime;
    { Its place in the single order, which is Written plus the offset for its
      origin. }
    Ordered: TDateTime;
    { Whether the line began with a timestamp of its own. A continuation - a
      stack trace, a wrapped message - has none, and its first characters are
      text rather than a time to be replaced. }
    HasOwnTime: Boolean;
    Origin: TLogOrigin;
  end;

  TMergedLogLines = array of TMergedLogLine;

{ The timestamp at the head of a log line, if it has one. }
function ParseLogTimestamp(const ALine: string; out AWhen: TDateTime): Boolean;

{ The moment a batch says it was sent, from its first line. False when the
  batch carries no such line - which is what a peer older than 0.3.156 sends,
  and is not an error. }
function ParseBatchSentAt(const ABatch: string; out ASentAt: TDateTime;
  out ARemainder: string): Boolean;

{ The offset to add to the peer's timestamps to place them on this machine's
  clock, in milliseconds. ASentAt is what the batch said; AReceivedAt is when
  it arrived here. Positive when the peer's clock is behind. }
function ObservedClockOffsetMs(const ASentAt, AReceivedAt: TDateTime): Int64;

{ Both machines' lines in one order.

  APeerOffsetMs is added to the peer's timestamps for ordering only; nothing
  written is altered. Lines that carry no timestamp of their own follow the
  line above them, whichever machine wrote it, because that is what they are.

  Stable: two lines placed at the same moment keep the order they were given
  in, and the assistant's come first, so a session reads as the technician
  doing something and the assisted machine answering. }
function MergeLogs(const AAssistantLines, AAssistedLines: array of string;
  APeerOffsetMs: Int64): TMergedLogLines;

{ The merged lines as text, each tagged with the machine that wrote it. }
function FormatMergedLog(const ALines: TMergedLogLines): string;

{ The header a merged file opens with, saying what was done to it. Nothing
  here is a log line, and it is what stops a reader trusting an order that was
  computed rather than observed. }
function MergedLogHeader(APeerOffsetMs: Int64; AOffsetMeasured: Boolean;
  AAssistantLines, AAssistedLines: Integer): string;

implementation

function ParseLogTimestamp(const ALine: string; out AWhen: TDateTime): Boolean;
var
  Milliseconds: Word;
  Values: array[0..5] of Integer;
  Index: Integer;
  Positions: array[0..5] of Integer = (1, 6, 9, 12, 15, 18);
  Widths: array[0..5] of Integer = (4, 2, 2, 2, 2, 2);
begin
  Result := False;
  AWhen := 0;
  if Length(ALine) < LOG_TIMESTAMP_LENGTH then
    Exit;
  if (ALine[5] <> '-') or (ALine[8] <> '-') or (ALine[11] <> ' ') or
    (ALine[14] <> ':') or (ALine[17] <> ':') or (ALine[20] <> '.') then
    Exit;
  for Index := 0 to 5 do
    if not TryStrToInt(Copy(ALine, Positions[Index], Widths[Index]),
      Values[Index]) then
      Exit;
  if not TryStrToInt(Copy(ALine, 21, 3), Index) then
    Exit;
  Milliseconds := Word(Index);
  try
    AWhen := EncodeDate(Values[0], Values[1], Values[2]) +
      EncodeTime(Values[3], Values[4], Values[5], Milliseconds);
  except
    on E: Exception do
      Exit;
  end;
  Result := True;
end;

function ParseBatchSentAt(const ABatch: string; out ASentAt: TDateTime;
  out ARemainder: string): Boolean;
var
  Break_: SizeInt;
  First: string;
begin
  Result := False;
  ASentAt := 0;
  ARemainder := ABatch;
  if Copy(ABatch, 1, Length(LOG_BATCH_TIME_PREFIX)) <> LOG_BATCH_TIME_PREFIX
  then
    Exit;
  Break_ := Pos(#10, ABatch);
  if Break_ = 0 then
  begin
    First := ABatch;
    ARemainder := '';
  end
  else
  begin
    First := Copy(ABatch, 1, Break_ - 1);
    ARemainder := Copy(ABatch, Break_ + 1, Length(ABatch));
  end;
  First := Trim(Copy(First, Length(LOG_BATCH_TIME_PREFIX) + 1, Length(First)));
  Result := ParseLogTimestamp(First, ASentAt);
  if not Result then
    ARemainder := ABatch;
end;

function ObservedClockOffsetMs(const ASentAt, AReceivedAt: TDateTime): Int64;
begin
  Result := Round((AReceivedAt - ASentAt) * 24 * 60 * 60 * 1000);
end;

function MergeLogs(const AAssistantLines, AAssistedLines: array of string;
  APeerOffsetMs: Int64): TMergedLogLines;
var
  Offset: TDateTime;

  { Turns one machine's lines into placed ones. A line with no timestamp of
    its own belongs to the line above it and is given the same place. }
  procedure Collect(const ALines: array of string; AOrigin: TLogOrigin;
    AShift: TDateTime);
  var
    Index: Integer;
    Last: TDateTime;
    LastOrdered: TDateTime;
    Placed: TMergedLogLine;
    When: TDateTime;
  begin
    Last := 0;
    LastOrdered := 0;
    for Index := 0 to High(ALines) do
    begin
      Placed := Default(TMergedLogLine);
      Placed.Text := ALines[Index];
      Placed.Origin := AOrigin;
      if ParseLogTimestamp(ALines[Index], When) then
      begin
        Placed.Written := When;
        Placed.Ordered := When + AShift;
        Placed.HasOwnTime := True;
        Last := Placed.Written;
        LastOrdered := Placed.Ordered;
      end
      else
      begin
        Placed.Written := Last;
        Placed.Ordered := LastOrdered;
      end;
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Placed;
    end;
  end;

  { Merged rather than sorted: each machine's lines are already in order, and
    walking the two in step keeps lines placed at the same moment in the order
    they were given, which no comparison sort promises. }
  procedure MergeInPlace(AFirstCount: Integer);
  var
    Merged: TMergedLogLines;
    Left: Integer;
    Right: Integer;
    Total: Integer;
  begin
    Total := Length(Result);
    SetLength(Merged, Total);
    Left := 0;
    Right := AFirstCount;
    Total := 0;
    while (Left < AFirstCount) or (Right < Length(Result)) do
    begin
      if Left >= AFirstCount then
      begin
        Merged[Total] := Result[Right];
        Inc(Right);
      end
      else if Right >= Length(Result) then
      begin
        Merged[Total] := Result[Left];
        Inc(Left);
      end
      else if Result[Right].Ordered < Result[Left].Ordered then
      begin
        Merged[Total] := Result[Right];
        Inc(Right);
      end
      else
      begin
        { Equal places go to the assistant first: a session reads as this
          machine doing something and the other answering. }
        Merged[Total] := Result[Left];
        Inc(Left);
      end;
      Inc(Total);
    end;
    Result := Merged;
  end;

var
  AssistantCount: Integer;
begin
  Result := nil;
  Offset := APeerOffsetMs / (24 * 60 * 60 * 1000);
  Collect(AAssistantLines, loAssistant, 0);
  AssistantCount := Length(Result);
  Collect(AAssistedLines, loAssisted, Offset);
  MergeInPlace(AssistantCount);
end;

function FormatMergedLog(const ALines: TMergedLogLines): string;
var
  Builder: TStringList;
  Index: Integer;
  Own: string;
  Rest: string;
  Tag: string;
begin
  Builder := TStringList.Create;
  try
    Builder.LineBreak := LineEnding;
    for Index := 0 to High(ALines) do
    begin
      if ALines[Index].Origin = loAssistant then
        Tag := '[ASSISTANT]'
      else
        Tag := '[ASSISTED] ';
      if ALines[Index].HasOwnTime then
        Rest := Copy(ALines[Index].Text, LOG_TIMESTAMP_LENGTH + 1,
          Length(ALines[Index].Text))
      else
        { No time of its own: the whole line is text. }
        Rest := ' ' + ALines[Index].Text;
      { The head of the line is the time the file is ordered by, so that
        reading down the file is reading forward in time. A file whose
        timestamps ran backwards would be read as broken however carefully the
        header explained it - which is what the first version of this looked
        like against a real session.

        Where that is not what the machine's own clock said, its own reading
        follows the tag in brackets and nothing is lost: the correction is
        visible on the line it was applied to, and the original is still
        there to be found. }
      Own := '';
      if ALines[Index].HasOwnTime and
        (ALines[Index].Ordered <> ALines[Index].Written) then
        Own := ' [own ' + FormatDateTime('hh:nn:ss.zzz',
          ALines[Index].Written) + ']';
      if ALines[Index].Ordered > 0 then
        Builder.Add(FormatDateTime(LOG_TIMESTAMP_FORMAT,
          ALines[Index].Ordered) + ' ' + Tag + Own + Rest)
      else
        Builder.Add(StringOfChar(' ', LOG_TIMESTAMP_LENGTH) + ' ' + Tag +
          Own + Rest);
    end;
    Result := Builder.Text;
  finally
    Builder.Free;
  end;
end;

function MergedLogHeader(APeerOffsetMs: Int64; AOffsetMeasured: Boolean;
  AAssistantLines, AAssistedLines: Integer): string;
begin
  Result := '# LetsAssist merged session log' + LineEnding +
    '# [ASSISTANT] ' + IntToStr(AAssistantLines) + ' lines, [ASSISTED] ' +
    IntToStr(AAssistedLines) + ' lines' + LineEnding;
  if AOffsetMeasured then
    Result := Result +
      '# Each line keeps the time its own machine wrote. For ordering only,' +
      LineEnding +
      '# the assisted machine''s times were shifted by ' +
      IntToStr(APeerOffsetMs) + ' ms, measured from the' + LineEnding +
      '# batches themselves. Two clocks, one order.' + LineEnding
  else
    Result := Result +
      '# The two clocks could not be compared - the assisted machine sent no' +
      LineEnding +
      '# time with its batches - so the order is by raw timestamp and may' +
      LineEnding +
      '# put an effect before its cause.' + LineEnding;
  Result := Result + '#' + LineEnding;
end;

end.
