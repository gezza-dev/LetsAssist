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
    FLock: TRTLCriticalSection;
    function LevelName(ALevel: TLogLevel): string;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    procedure Log(ALevel: TLogLevel; const AMessage: string);
    property FileName: string read FFileName;
  end;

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
  InitCriticalSection(FLock);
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
  Line := UTF8String(FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + ' [' +
    LevelName(ALevel) + '] ' + AMessage + LineEnding);
  EnterCriticalSection(FLock);
  try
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

end.
