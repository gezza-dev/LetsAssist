program LogShareTests;

{$mode objfpc}{$H+}
{$interfaces corba}

{ The log share, on its own, before a session is involved.

  It sits underneath every line the application writes, which is the most
  dangerous place in the program to put anything: a fault here costs the
  evidence of every other fault. So what is checked is mostly what it must
  never do - lose a line, grow without bound, hand out more than it was asked
  for, or let a failure of its own reach the caller. }

uses
  LetsAssistLog,
  LetsAssistLogShare,
  LetsAssistProtocol,
  SysUtils;

type
  { Remembers what it was given, and can be told to fail. }
  TRecordingLogger = class(TObject, ILogger)
  private
    FFail: Boolean;
    FLines: array of string;
  public
    procedure Log(ALevel: TLogLevel; const AMessage: string);
    function Count: Integer;
    function Line(AIndex: Integer): string;
    property Fail: Boolean read FFail write FFail;
  end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure TRecordingLogger.Log(ALevel: TLogLevel; const AMessage: string);
begin
  SetLength(FLines, Length(FLines) + 1);
  FLines[High(FLines)] := AMessage;
  if FFail then
    raise Exception.Create('the logger underneath failed');
end;

function TRecordingLogger.Count: Integer;
begin
  Result := Length(FLines);
end;

function TRecordingLogger.Line(AIndex: Integer): string;
begin
  Result := FLines[AIndex];
end;

function CountLines(const ABatch: UTF8String): Integer;
var
  Index: SizeInt;
begin
  if ABatch = '' then
    Exit(0);
  Result := 1;
  for Index := 1 to Length(ABatch) do
    if ABatch[Index] = #10 then
      Inc(Result);
end;

{ Sharing is a copy, never a diversion. }
procedure RunAlwaysWritesLocally;
var
  Inner: TRecordingLogger;
  Share: TLetsAssistLogShare;
begin
  Inner := TRecordingLogger.Create;
  Share := TLetsAssistLogShare.Create(Inner);
  try
    Share.Log(llInfo, 'before sharing');
    Share.StartSharing;
    Share.Log(llInfo, 'while sharing');
    Share.StopSharing;
    Share.Log(llInfo, 'after sharing');
    Check(Inner.Count = 3, 'The logger underneath did not receive every line');
    Check(Inner.Line(0) = 'before sharing', 'The first line was changed');
    Check(Inner.Line(2) = 'after sharing', 'The last line was changed');
  finally
    Share.Free;
    Inner.Free;
  end;
  WriteLn('Every line reaches the local log: OK');
end;

{ Nothing is kept until a session asks, and nothing survives its end. }
procedure RunSharesOnlyWhenAsked;
var
  Inner: TRecordingLogger;
  Share: TLetsAssistLogShare;
begin
  Inner := TRecordingLogger.Create;
  Share := TLetsAssistLogShare.Create(Inner);
  try
    Share.Log(llInfo, 'before');
    Check(Share.TakeBatch(4096) = '', 'A line was kept before sharing began');
    Share.StartSharing;
    Share.Log(llInfo, 'during');
    Check(Pos('during', string(Share.TakeBatch(4096))) > 0,
      'A line was not kept while sharing');
    Share.Log(llInfo, 'unsent');
    Share.StopSharing;
    Check(Share.TakeBatch(4096) = '',
      'Lines survived the end of the session that asked for them');
  finally
    Share.Free;
    Inner.Free;
  end;
  WriteLn('Kept only while a session asks: OK');
end;

{ Debug is where the per-frame chatter lives. }
procedure RunLevelFilter;
var
  Batch: UTF8String;
  Inner: TRecordingLogger;
  Share: TLetsAssistLogShare;
begin
  Inner := TRecordingLogger.Create;
  Share := TLetsAssistLogShare.Create(Inner);
  try
    Share.StartSharing(llInfo);
    Share.Log(llDebug, 'chatter');
    Share.Log(llInfo, 'ordinary');
    Share.Log(llError, 'trouble');
    Batch := Share.TakeBatch(4096);
    Check(Pos('chatter', string(Batch)) = 0, 'Debug crossed at the info level');
    Check(Pos('ordinary', string(Batch)) > 0, 'An info line did not cross');
    Check(Pos('trouble', string(Batch)) > 0, 'An error line did not cross');
    { And the local log still has all three: filtering is about what crosses,
      never about what is written down here. }
    Check(Inner.Count = 3, 'The level filter reached the local log');

    Share.StartSharing(llDebug);
    Share.Log(llDebug, 'wanted now');
    Check(Pos('wanted now', string(Share.TakeBatch(4096))) > 0,
      'Debug did not cross when it was asked for');
  finally
    Share.Free;
    Inner.Free;
  end;
  WriteLn('Level filter: OK');
end;

{ A queue that grew without bound would turn a diagnostic into a leak. }
procedure RunBoundedQueue;
var
  Batch: UTF8String;
  Index: Integer;
  Inner: TRecordingLogger;
  Share: TLetsAssistLogShare;
begin
  Inner := TRecordingLogger.Create;
  { The floor the constructor enforces, so the arithmetic here is known. }
  Share := TLetsAssistLogShare.Create(Inner, 1024);
  try
    Share.StartSharing;
    for Index := 1 to 200 do
      Share.Log(llInfo, Format('line %d padded out to make it wider', [Index]));
    Check(Inner.Count = 200, 'The local log lost lines to the queue limit');
    Check(Share.DroppedLines > 0, 'Nothing was dropped by a full queue');
    { What survives is the end of the run, not the beginning: the newest lines
      are the ones nearest whatever is being diagnosed. }
    Batch := '';
    repeat
      Batch := Batch + Share.TakeBatch(4096);
    until Share.TakeBatch(1) = '';
    Check(Pos('line 200', string(Batch)) > 0,
      'The newest line was dropped instead of the oldest');
    Check(Pos('line 1 padded', string(Batch)) = 0,
      'The oldest line survived a full queue');
  finally
    Share.Free;
    Inner.Free;
  end;
  WriteLn('Bounded queue drops the oldest: OK');
end;

{ The batch is carried by a message with a fixed limit, so a batch over that
  limit would be refused by the peer rather than delivered. }
procedure RunBatchNeverExceedsItsBudget;
var
  Batch: UTF8String;
  Index: Integer;
  Inner: TRecordingLogger;
  Share: TLetsAssistLogShare;
begin
  Inner := TRecordingLogger.Create;
  Share := TLetsAssistLogShare.Create(Inner, 64 * 1024);
  try
    Share.StartSharing;
    for Index := 1 to 100 do
      Share.Log(llInfo, StringOfChar('x', 300));
    repeat
      Batch := Share.TakeBatch(LETSASSIST_MAX_LOG_BATCH_SIZE);
      Check(Length(Batch) <= LETSASSIST_MAX_LOG_BATCH_SIZE,
        Format('A batch of %d bytes exceeded the %d-byte limit',
        [Length(Batch), LETSASSIST_MAX_LOG_BATCH_SIZE]));
      { And what it produced has to survive the encoder that will carry it. }
      if Batch <> '' then
        EncodeLogLines(Batch);
    until Batch = '';

    { One line longer than a whole batch: cut, rather than left at the head of
      the queue for ever, blocking every line behind it. }
    Share.Log(llInfo, StringOfChar('y', LETSASSIST_MAX_LOG_BATCH_SIZE * 2));
    Share.Log(llInfo, 'the line behind it');
    Batch := Share.TakeBatch(LETSASSIST_MAX_LOG_BATCH_SIZE);
    Check(Length(Batch) <= LETSASSIST_MAX_LOG_BATCH_SIZE,
      'An over-long line produced a batch over the limit');
    Check(Copy(string(Batch), Length(Batch) - 2, 3) = '...',
      'An over-long line was not marked as cut');
    Batch := Share.TakeBatch(LETSASSIST_MAX_LOG_BATCH_SIZE);
    Check(Pos('the line behind it', string(Batch)) > 0,
      'An over-long line blocked the one behind it');
  finally
    Share.Free;
    Inner.Free;
  end;
  WriteLn('A batch never exceeds its budget: OK');
end;

{ Whole lines only. Half a line is not a log entry, and its remainder would
  land in front of the next line's timestamp. }
procedure RunWholeLinesOnly;
var
  Batch: UTF8String;
  Inner: TRecordingLogger;
  Share: TLetsAssistLogShare;
begin
  Inner := TRecordingLogger.Create;
  Share := TLetsAssistLogShare.Create(Inner);
  try
    Share.StartSharing;
    Share.Log(llInfo, StringOfChar('a', 100));
    Share.Log(llInfo, StringOfChar('b', 100));
    Share.Log(llInfo, StringOfChar('c', 100));
    { Room for one line and a fraction of the next. }
    Batch := Share.TakeBatch(180);
    Check(CountLines(Batch) = 1, Format('A budget of 180 bytes took %d lines',
      [CountLines(Batch)]));
    Check(Pos(StringOfChar('a', 100), string(Batch)) > 0,
      'The first line was not the one taken');
    Check(Pos('b', string(Batch)) = 0, 'Part of the second line came with it');
    Batch := Share.TakeBatch(4096);
    Check(CountLines(Batch) = 2, 'The rest did not come out together');
  finally
    Share.Free;
    Inner.Free;
  end;
  WriteLn('Whole lines only: OK');
end;

{ Diagnostics must never be what brings a session down. }
procedure RunFailureIsSwallowed;
var
  Inner: TRecordingLogger;
  Share: TLetsAssistLogShare;
  Reached: Boolean;
begin
  Inner := TRecordingLogger.Create;
  Share := TLetsAssistLogShare.Create(Inner);
  try
    Share.StartSharing;
    Inner.Fail := True;
    Reached := False;
    try
      Share.Log(llInfo, 'while the logger underneath is failing');
      Reached := True;
    except
      { A failure of the logger underneath is the one thing this cannot
        swallow - it happens before the copy is taken - but it must not be
        turned into something worse. }
    end;
    Check(Inner.Count = 1, 'The failing line never reached the local log');
    Inner.Fail := False;
    Share.Log(llInfo, 'afterwards');
    Check(Pos('afterwards', string(Share.TakeBatch(4096))) > 0,
      'The share stopped working after a failure underneath');
    if not Reached then
      WriteLn('  (the logger underneath raised, which the caller sees)');
  finally
    Share.Free;
    Inner.Free;
  end;
  WriteLn('A failure underneath does not stop the share: OK');
end;

{ The line that crosses carries its own timestamp and level, in the shape the
  file logger writes, because the two are merged later. }
procedure RunLineShape;
var
  Batch: string;
  Inner: TRecordingLogger;
  Share: TLetsAssistLogShare;
begin
  Inner := TRecordingLogger.Create;
  Share := TLetsAssistLogShare.Create(Inner);
  try
    Share.StartSharing;
    Share.Log(llWarning, 'something worth reading');
    Batch := string(Share.TakeBatch(4096));
    Check(Length(Batch) > 30, 'The shared line carries no header');
    { yyyy-mm-dd hh:nn:ss.zzz [WARN] message }
    Check((Batch[5] = '-') and (Batch[8] = '-') and (Batch[14] = ':') and
      (Batch[17] = ':') and (Batch[20] = '.'),
      'The shared line does not begin with a timestamp: ' + Batch);
    Check(Pos('[WARN] something worth reading', Batch) > 0,
      'The shared line does not carry its level and message: ' + Batch);
  finally
    Share.Free;
    Inner.Free;
  end;
  WriteLn('Shared lines keep the file logger''s shape: OK');
end;

begin
  try
    RunAlwaysWritesLocally;
    RunSharesOnlyWhenAsked;
    RunLevelFilter;
    RunBoundedQueue;
    RunBatchNeverExceedsItsBudget;
    RunWholeLinesOnly;
    RunFailureIsSwallowed;
    RunLineShape;
    WriteLn('LetsAssist log share tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
