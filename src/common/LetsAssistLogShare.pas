unit LetsAssistLogShare;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  Classes,
  LetsAssistLog,
  SysUtils;

{ A logger that writes where it always wrote and, while a session asks for it,
  keeps a copy of each line for the other machine.

  The reason it exists is that a session has two logs and a fault has one
  story. Reading them side by side means opening two files, from two clocks,
  and reconstructing by eye an order that the machines already knew - and once
  the software is in other people's hands, it means asking a stranger to find
  a file and send it before anything can be looked at at all.

  Four things it must never do, and each has shaped it.

  It must never lose a line locally. Whatever happens to the copy - the queue
  fills, the session ends, the peer is not listening - the line reaches the
  logger underneath first and unconditionally. Sharing is a copy, never a
  diversion.

  It must never grow without bound. A session that shares faster than it sends
  would turn a diagnostic into a leak, so the queue is capped in bytes. When
  it is full the oldest lines go, because the newest are the ones nearest to
  whatever is being diagnosed, and the number lost is counted and reported
  rather than hidden.

  It must never take the session down. Every failure here is swallowed, in
  the same spirit as the file logger it wraps.

  And it must never send by itself. It only ever holds lines; the session
  takes them when it has room, which is what keeps a log storm from competing
  with the screen for a slow uplink. }

const
  { Enough for a session's worth of ordinary lines - a busy minute produces
    about eight kilobytes - and small enough that a peer which stops taking
    them cannot cost this machine anything that matters. }
  DEFAULT_LOG_SHARE_LIMIT = 256 * 1024;

type
  TLetsAssistLogShare = class(TObject, ILogger)
  private
    FDroppedLines: QWord;
    FInner: ILogger;
    FLimitBytes: SizeInt;
    FLock: TRTLCriticalSection;
    FMinimumLevel: TLogLevel;
    FPending: TStringList;
    FPendingBytes: SizeInt;
    FSharedLines: QWord;
    FSharing: Boolean;
    { Set while a line is being queued, so that anything logged underneath
      this - by the list, by the formatting, by an exception handler - is
      written locally and not queued again. }
    FInside: Boolean;
    function Format(ALevel: TLogLevel; const AMessage: string): string;
    function LevelName(ALevel: TLogLevel): string;
    procedure TrimToLimit;
  public
    { AInner is where every line goes, always. }
    constructor Create(AInner: ILogger;
      ALimitBytes: SizeInt = DEFAULT_LOG_SHARE_LIMIT);
    destructor Destroy; override;
    procedure Log(ALevel: TLogLevel; const AMessage: string);
    { Begins keeping a copy of every line at or above AMinimumLevel. Debug is
      excluded by default: it is where the per-frame chatter lives, and a
      session's worth of it would be most of what crossed. }
    procedure StartSharing(AMinimumLevel: TLogLevel = llInfo);
    { Stops keeping copies and forgets what was kept. }
    procedure StopSharing;
    { Takes at most AMaxBytes of whole lines, joined by line feeds, and
      removes them from the queue. Empty when there is nothing to send.

      Whole lines only: half a line is not a log entry, and a batch that split
      one would put the remainder in front of the next line's timestamp. }
    function TakeBatch(AMaxBytes: SizeInt): UTF8String;
    { Lines the queue could not hold. Worth reporting once a session: it is
      the difference between a log with a gap and a log that is complete. }
    property DroppedLines: QWord read FDroppedLines;
    { Lines handed over so far. }
    property SharedLines: QWord read FSharedLines;
    property Sharing: Boolean read FSharing;
  end;

implementation

constructor TLetsAssistLogShare.Create(AInner: ILogger;
  ALimitBytes: SizeInt);
begin
  inherited Create;
  if AInner = nil then
    raise EArgumentNilException.Create('A log share needs a logger to wrap');
  InitCriticalSection(FLock);
  FInner := AInner;
  FLimitBytes := ALimitBytes;
  if FLimitBytes < 1024 then
    FLimitBytes := 1024;
  FPending := TStringList.Create;
  FMinimumLevel := llInfo;
end;

destructor TLetsAssistLogShare.Destroy;
begin
  FPending.Free;
  FInner := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TLetsAssistLogShare.LevelName(ALevel: TLogLevel): string;
begin
  case ALevel of
    llDebug:
      Result := 'DEBUG';
    llInfo:
      Result := 'INFO';
    llWarning:
      Result := 'WARN';
    llError:
      Result := 'ERROR';
  else
    Result := 'INFO';
  end;
end;

{ The same shape the file logger writes, because the two are merged later and
  a merge of two shapes is a parser nobody wants to write. }
function TLetsAssistLogShare.Format(ALevel: TLogLevel;
  const AMessage: string): string;
begin
  Result := FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + ' [' +
    LevelName(ALevel) + '] ' + AMessage;
end;

{ Oldest first, because the newest line is the one nearest to whatever is
  being looked for. }
procedure TLetsAssistLogShare.TrimToLimit;
begin
  while (FPending.Count > 0) and (FPendingBytes > FLimitBytes) do
  begin
    Dec(FPendingBytes, Length(UTF8String(FPending[0])) + 1);
    FPending.Delete(0);
    Inc(FDroppedLines);
  end;
  if FPendingBytes < 0 then
    FPendingBytes := 0;
end;

procedure TLetsAssistLogShare.Log(ALevel: TLogLevel; const AMessage: string);
var
  Line: string;
begin
  { First and unconditionally. Everything below this may fail; this may not
    be skipped. }
  FInner.Log(ALevel, AMessage);
  if not FSharing then
    Exit;
  if ALevel < FMinimumLevel then
    Exit;
  try
    EnterCriticalSection(FLock);
    try
      if FInside or not FSharing then
        Exit;
      FInside := True;
      try
        Line := Format(ALevel, AMessage);
        FPending.Add(Line);
        Inc(FPendingBytes, Length(UTF8String(Line)) + 1);
        TrimToLimit;
      finally
        FInside := False;
      end;
    finally
      LeaveCriticalSection(FLock);
    end;
  except
    { Diagnostics must never be what brings a session down. }
  end;
end;

procedure TLetsAssistLogShare.StartSharing(AMinimumLevel: TLogLevel);
begin
  EnterCriticalSection(FLock);
  try
    FMinimumLevel := AMinimumLevel;
    FPending.Clear;
    FPendingBytes := 0;
    FDroppedLines := 0;
    FSharedLines := 0;
    FSharing := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLetsAssistLogShare.StopSharing;
begin
  EnterCriticalSection(FLock);
  try
    FSharing := False;
    FPending.Clear;
    FPendingBytes := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLetsAssistLogShare.TakeBatch(AMaxBytes: SizeInt): UTF8String;
var
  Line: UTF8String;
  Queued: SizeInt;
  Taken: SizeInt;
begin
  Result := '';
  if AMaxBytes <= 0 then
    Exit;
  EnterCriticalSection(FLock);
  try
    Taken := 0;
    while FPending.Count > 0 do
    begin
      Line := UTF8String(FPending[0]);
      { Measured before any cutting: what leaves the queue is the whole line,
        whatever part of it goes into this batch. }
      Queued := Length(Line) + 1;
      { A line longer than the whole budget is cut rather than left to sit at
        the head of the queue for ever. The contract this returns under is
        that a batch never exceeds what was asked for - the message that
        carries it is bounded, and a batch over the bound would be refused by
        the peer rather than delivered. }
      if Length(Line) > AMaxBytes then
        Line := Copy(Line, 1, AMaxBytes - 3) + '...';
      { The separator counts against the budget. }
      if (Taken > 0) and (Taken + Length(Line) + 1 > AMaxBytes) then
        Break;
      if Taken = 0 then
        Result := Line
      else
        Result := Result + #10 + Line;
      Inc(Taken, Length(Line) + 1);
      Dec(FPendingBytes, Queued);
      FPending.Delete(0);
      Inc(FSharedLines);
      if Taken >= AMaxBytes then
        Break;
    end;
    if FPendingBytes < 0 then
      FPendingBytes := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
