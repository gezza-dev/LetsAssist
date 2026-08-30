program LastResortLogTests;

{$mode objfpc}{$H+}

{ Proves that a fault nothing else catches still reaches the log file.

  This is the mechanism that was missing twice: a crash ended the process with
  the log stopping mid-sentence, so the fault had to be reasoned out from what
  was absent rather than read. The check has to be end to end - the handler
  only runs while the process is dying, so it cannot be exercised in-process
  without ending this one. The test therefore re-runs itself in a child that
  is meant to die, and then reads what the child left behind. }

uses
  Classes,
  LetsAssistLog,
  SysUtils;

const
  CRASH_MARKER = 'a fault no handler will catch';

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure RunChild(const ALogPath: string);
begin
  InstallLastResortLogging(TFileLogger.Create(ALogPath));
  { Nothing here catches this, exactly as a worker thread would not. }
  raise Exception.Create(CRASH_MARKER);
end;

procedure RunParent;
var
  Contents: TStringList;
  ExitCode: Integer;
  LogPath: string;
  Recorded: string;
begin
  LogPath := IncludeTrailingPathDelimiter(GetTempDir) +
    'letsassist-last-resort-' + IntToStr(GetProcessID) + '.log';
  if FileExists(LogPath) then
    DeleteFile(LogPath);
  WriteLn('  the child below is meant to die; the runtime''s report is the point');
  ExitCode := ExecuteProcess(ParamStr(0), ['crash', LogPath]);
  Check(ExitCode <> 0,
    'The child survived a fault it was supposed to die from');
  Check(FileExists(LogPath),
    'A fatal fault left no log file behind');
  Contents := TStringList.Create;
  try
    Contents.LoadFromFile(LogPath);
    Recorded := Contents.Text;
  finally
    Contents.Free;
    DeleteFile(LogPath);
  end;
  Check(Pos(CRASH_MARKER, Recorded) > 0,
    'The fatal fault was not described in the log: ' + Recorded);
  Check(Pos('Unhandled Exception', Recorded) > 0,
    'The log did not name the fault as unhandled: ' + Recorded);
  Check(Pos('[ERROR]', Recorded) > 0,
    'The fatal fault was not recorded at error level: ' + Recorded);
  WriteLn('LetsAssist last-resort fault logging tests: OK');
end;

begin
  if ParamStr(1) = 'crash' then
  begin
    RunChild(ParamStr(2));
    Halt(0);
  end;
  try
    RunParent;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
