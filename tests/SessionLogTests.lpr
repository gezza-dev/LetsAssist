program SessionLogTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes, SysUtils, LetsAssistLog, LetsAssistLogPaths, LetsAssistLogArchive;
procedure Check(B: Boolean; const Message: string);
begin if not B then raise Exception.Create(Message); end;
function ReadText(const Path: string): string;
var L: TStringList;
begin L := TStringList.Create; try L.LoadFromFile(Path); Result := L.Text; finally L.Free; end; end;
var Root, App, First, Second, Old, Recent, Unknown, Boundary, Manifest, Received: string;
  Logger: TFileLogger; G: TGUID; Stamp: TDateTime; Count: Integer;
procedure Put(const Path: string; Age: Integer);
var S: TFileStream;
begin
  S := TFileStream.Create(Path, fmCreate); S.Free;
  Check(FileSetDate(Path, DateTimeToFileDate(Stamp - Age)) = 0, 'Cannot set test age');
end;
begin
  try
    CreateGUID(G); Root := IncludeTrailingPathDelimiter(GetTempDir) + 'LetsAssistSessionLog-' + GUIDToString(G) + DirectorySeparator;
    ForceDirectories(Root + 'Logs'); ForceDirectories(Root + 'LogArchive/received');
    App := Root + 'Logs/LetsAssist-application-test.log';
    Logger := TFileLogger.Create(App);
    try
      Logger.Log(llInfo, 'application-only sentinel');
      Logger.BeginSession(Root + 'Logs'); First := Logger.FileName;
      Logger.Log(llDebug, 'first-session-only sentinel');
      Logger.BeginSession(Root + 'Logs'); Check(Logger.FileName = First, 'Duplicate state rotated log');
      Logger.EndSession; Logger.Log(llInfo, 'between sessions sentinel');
      Logger.BeginSession(Root + 'Logs'); Second := Logger.FileName;
      Logger.Log(llDebug, 'second-session-only sentinel');
      Check(First <> Second, 'Reconnect reused first file');
      Check(Pos('first-session-only', ReadText(Second)) = 0, 'Historical lines leaked into new session');
      Check(Pos('application-only', ReadText(First)) = 0, 'App history leaked into session');
      Check(Pos('between sessions', ReadText(App)) > 0, 'Application diagnostics lost');
      Check(Pos('first-session-only', ReadText(First)) > 0, 'First session lost');
      Stamp := EncodeDate(2026, 9, 7);
      Old := Root + 'Logs/LetsAssist-session-old.log'; Put(Old, 31);
      Recent := Root + 'Logs/LetsAssist-session-recent.log'; Put(Recent, 29);
      Boundary := Root + 'Logs/LetsAssist-session-boundary.log'; Put(Boundary, 30);
      Unknown := Root + 'Logs/personal-note.log'; Put(Unknown, 90);
      Manifest := Root + 'Logs/LetsAssist-merged-test.manifest'; Put(Manifest, 31);
      Received := Root + 'LogArchive/received/0123456789ABCDEF0123456789ABCDEF.log'; Put(Received, 31);
      Put(Root + 'LetsAssist-session.log', 31);
      Put(Root + 'LetsAssist-session-peer.log', 31);
      Put(Root + 'security-events-v1.log.previous', 31);
      FileSetDate(Second, DateTimeToFileDate(Stamp - 90));
      FileSetDate(App, DateTimeToFileDate(Stamp - 90));
      Count := PruneDiagnosticLogs(Root, Second, App, Stamp);
      Check(Count = 6, 'Wrong retention count: ' + IntToStr(Count));
      Check(not FileExists(Old) and not FileExists(Manifest) and not FileExists(Received), 'Expired logs retained');
      Check(FileExists(Recent) and FileExists(Boundary), '30-day boundary deleted');
      Check(FileExists(Unknown) and FileExists(Second) and FileExists(App), 'Unrelated/active file deleted');
    finally Logger.Free; end;
    WriteLn('Session isolation, reconnect, application diagnostics, 30-day retention and active-file exclusion: OK');
  except on E: Exception do begin WriteLn(StdErr, E.Message); Halt(1); end; end;
end.
