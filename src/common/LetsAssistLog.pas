unit LetsAssistLog;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  Classes,
  SysUtils;

type
  TLogLevel = (
    llDebug,
    llInfo,
    llWarning,
    llError
  );

  ILogger = interface
    procedure Log(ALevel: TLogLevel; const AMessage: string);
  end;

  TNullLogger = class(TObject, ILogger)
  public
    procedure Log(ALevel: TLogLevel; const AMessage: string);
  end;

  TConsoleLogger = class(TObject, ILogger)
  private
    function LevelName(ALevel: TLogLevel): string;
  public
    procedure Log(ALevel: TLogLevel; const AMessage: string);
  end;

  { Appends each line to a file and flushes it immediately, so a process that
    dies still leaves its last words behind. The GUI keeps its log in a memo
    fed by a queue that the UI timer drains, which is fine until the crash it
    would have explained also takes the window with it - that is exactly what
    happened to the 0.3.102 and 0.3.103 assistant crashes, where the only
    surviving evidence was a fragment the project owner managed to read before
    the window closed.

    Every writer thread shares one file, so the write is serialised. Failures
    are swallowed: diagnostics must never be the thing that brings a session
    down. }
  TFileLogger = class(TObject, ILogger)
  private
    FFileName: string;
    FApplicationFile: string;
    FSessionActive: Boolean;
    FLock: TRTLCriticalSection;
    function LevelName(ALevel: TLogLevel): string;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    procedure Log(ALevel: TLogLevel; const AMessage: string);
    property FileName: string read FFileName;
    property ApplicationFileName: string read FApplicationFile;
    function SnapshotSize: Int64;
    function BeginSession(const ADirectory: string): Boolean;
    property SessionActive: Boolean read FSessionActive;
    procedure EndSession;
  end;

{ Writes a fault that nothing else caught to ALogger and then lets the runtime
  carry on with whatever it was going to do.

  Application.OnException only covers the main thread's message loop, and the
  MsQuic event handlers now guard themselves, but a capture, encoder or
  presenter thread that raises still ends the process in silence - and a
  runtime error such as a stack overflow or an invalid pointer operation is
  not an exception at all, so nothing sees it. A GUI application has no
  console for the runtime's own message to go to, so the process simply
  vanishes. Twice now that has cost a test run and produced a log that ends
  mid-sentence.

  The previous handlers are chained, so the runtime still terminates exactly
  as it did. Pass nil to stop, before the logger is freed. }
procedure InstallLastResortLogging(ALogger: ILogger);

implementation

procedure TNullLogger.Log(ALevel: TLogLevel; const AMessage: string);
begin
end;

function TConsoleLogger.LevelName(ALevel: TLogLevel): string;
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
  end;
end;

procedure TConsoleLogger.Log(ALevel: TLogLevel; const AMessage: string);
begin
  WriteLn(FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now), ' [',
    LevelName(ALevel), '] ', AMessage);
end;

constructor TFileLogger.Create(const AFileName: string);
begin
  inherited Create;
  FFileName := AFileName;
  FApplicationFile := AFileName;
  InitCriticalSection(FLock);
end;

function TFileLogger.BeginSession(const ADirectory: string): Boolean;
var G: TGUID; ID, Path: string; S: TFileStream;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    if FSessionActive then Exit;
    CreateGUID(G);
    ID := StringReplace(GUIDToString(G), '-', '', [rfReplaceAll]);
    ID := Copy(ID, 2, 32);
    Path := IncludeTrailingPathDelimiter(ADirectory) + 'LetsAssist-session-' +
      FormatDateTime('yyyymmdd-hhnnss', Now) + '-' + ID + '.log';
    S := TFileStream.Create(Path, fmCreate); S.Free;
    FFileName := Path;
    FSessionActive := True;
    Result := True;
  finally LeaveCriticalSection(FLock); end;
end;

procedure TFileLogger.EndSession;
begin
  EnterCriticalSection(FLock);
  try
    FSessionActive := False;
    FFileName := FApplicationFile;
  finally LeaveCriticalSection(FLock); end;
end;

function TFileLogger.SnapshotSize: Int64;
var S: TFileStream;
begin
  Result := 0;
  EnterCriticalSection(FLock);
  try
    if not FileExists(FFileName) then Exit;
    S := TFileStream.Create(FFileName, fmOpenRead or fmShareDenyNone);
    try Result := S.Size; finally S.Free; end;
  finally LeaveCriticalSection(FLock); end;
end;

destructor TFileLogger.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TFileLogger.LevelName(ALevel: TLogLevel): string;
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
  end;
end;

procedure TFileLogger.Log(ALevel: TLogLevel; const AMessage: string);
var
  Line: UTF8String;
  Stream: TFileStream;
begin
  if FFileName = '' then
    Exit;
  EnterCriticalSection(FLock);
  try
    { Stamped here rather than before the lock, so the times in the file run
      the same way the lines do.

      Taken outside it, two threads can read the clock in one order and reach
      the file in the other, and the file then holds a line dated two
      milliseconds before the line above it. That is invisible until somebody
      merges this file with another machine's and sorts by time - and then it
      is a line in the wrong place, in a file whose whole purpose is to say
      what happened in what order. The cost is that a line is dated when it
      was written down rather than when it happened, later by however long the
      lock was held; the gain is that the dates and the order agree. }
    Line := UTF8String(FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + ' [' +
      LevelName(ALevel) + '] ' + AMessage + LineEnding);
    try
      { Opened and closed per line rather than held open: the handle is then
        never in a half-written state when the process is killed, and the file
        stays readable while a session is running. }
      if FileExists(FFileName) then
        Stream := TFileStream.Create(FFileName, fmOpenWrite or fmShareDenyNone)
      else
        Stream := TFileStream.Create(FFileName, fmCreate or fmShareDenyNone);
      try
        Stream.Seek(0, soEnd);
        if Length(Line) > 0 then
          Stream.WriteBuffer(Line[1], Length(Line));
      finally
        Stream.Free;
      end;
    except
      { Diagnostics must never be what brings a session down. }
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

var
  LastResortLogger: ILogger = nil;
  PreviousExceptProc: TExceptProc = nil;
  PreviousErrorProc: TErrorProc = nil;
  LastResortInstalled: Boolean = False;

procedure ReportLastResort(const AWhat: string; AAddress: CodePointer);
var
  Target: ILogger;
begin
  Target := LastResortLogger;
  if not Assigned(Target) then
    Exit;
  try
    Target.Log(llError, AWhat + ' at $' + HexStr(PtrUInt(AAddress), 16) +
      '; the process is about to end');
  except
    { The heap may be the thing that is broken. There is nowhere left to
      report that to, and it must not make the ending any worse. }
  end;
end;

procedure LastResortExceptProc(Obj: TObject; Addr: CodePointer;
  FrameCount: Longint; Frame: PCodePointer);
var
  Description: string;
begin
  try
    if Obj is Exception then
      Description := 'Unhandled ' + Obj.ClassName + ': ' +
        Exception(Obj).Message
    else if Assigned(Obj) then
      Description := 'Unhandled ' + Obj.ClassName
    else
      Description := 'Unhandled fault';
    ReportLastResort(Description, Addr);
  except
  end;
  if Assigned(PreviousExceptProc) then
    PreviousExceptProc(Obj, Addr, FrameCount, Frame);
end;

procedure LastResortErrorProc(ErrNo: Longint; Address: CodePointer;
  Frame: Pointer);
begin
  try
    ReportLastResort('Runtime error ' + IntToStr(ErrNo), Address);
  except
  end;
  if Assigned(PreviousErrorProc) then
    PreviousErrorProc(ErrNo, Address, Frame);
end;

procedure InstallLastResortLogging(ALogger: ILogger);
begin
  LastResortLogger := ALogger;
  if not Assigned(ALogger) then
    Exit;
  if LastResortInstalled then
    Exit;
  LastResortInstalled := True;
  PreviousExceptProc := TExceptProc(ExceptProc);
  PreviousErrorProc := ErrorProc;
  ExceptProc := @LastResortExceptProc;
  ErrorProc := @LastResortErrorProc;
end;

end.
