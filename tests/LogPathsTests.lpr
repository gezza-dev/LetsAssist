program LogPathsTests;

{$mode objfpc}{$H+}

uses
  Classes,
  LetsAssistLogPaths,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

{ Where the files go.

  Worth stating in a test rather than only in the code, because moving them is
  the whole change: they used to be written beside the executable, which is a
  directory a program has no business writing to while it runs. The two
  working files and the finished record are deliberately not in the same
  place - the log directory holds merged files and nothing else, at any
  moment, which is what makes it safe to sweep. }
procedure TestDirectories;
var
  Data: string;
  Logs: string;
begin
  Data := LetsAssistDataDirectory;
  {$ifdef darwin}
  Check(Data = IncludeTrailingPathDelimiter(GetUserDir) +
    'Library/Application Support/LetsAssist/', 'macOS application data path is incorrect');
  {$endif}
  Logs := LetsAssistLogDirectory;
  Check(Data <> '', 'The data directory has no path');
  Check(Data[Length(Data)] = DirectorySeparator,
    'The data directory does not end with a separator');
  Check(Logs[Length(Logs)] = DirectorySeparator,
    'The log directory does not end with a separator');
  Check(Pos('LetsAssist', Data) > 0,
    'The data directory does not name the application');
  Check(Copy(Logs, 1, Length(Data)) = Data,
    'The log directory is not inside the data directory');
  Check(Logs = Data + 'Logs' + DirectorySeparator,
    'The log directory is not the Logs folder');

  { The working files are outside the swept directory, and the merged ones
    inside it. }
  Check(ExtractFilePath(SessionLogPath) = Data,
    'This machine''s own log is not in the data directory');
  Check(ExtractFilePath(PeerLogPath) = Data,
    'The other machine''s log is not in the data directory');
  Check(ExtractFilePath(MergedLogPath(Now)) = Logs,
    'A merged log is not in the log directory');
  Check(SessionLogPath <> PeerLogPath,
    'The two working logs share one path');
  WriteLn('Log directories: OK');
end;

{ A merged file's name says when it was written, and only a name this
  application wrote is read as one. }
procedure TestNames;
var
  When: TDateTime;

  procedure CheckRead(const AName: string; AYear, AMonth, ADay, AHour,
    AMinute, ASecond: Word);
  var
    Read: TDateTime;
  begin
    Check(MergedLogTimestamp(AName, Read), AName + ' was not recognised');
    Check(Abs(Read - EncodeDate(AYear, AMonth, ADay) -
      EncodeTime(AHour, AMinute, ASecond, 0)) < 1 / 86400000,
      AName + ' was read as the wrong moment');
  end;

  procedure CheckRefused(const AName, AWhat: string);
  begin
    Check(not MergedLogTimestamp(AName, When),
      AWhat + ' was read as one of ours: ' + AName);
  end;

begin
  CheckRead('LetsAssist-merged-20260904-121552.log',
    2026, 9, 4, 12, 15, 52);
  { The same name with a directory in front of it, which is how the sweep
    will actually meet it. }
  CheckRead('C:\Users\someone\AppData\Local\LetsAssist\Logs\' +
    'LetsAssist-merged-20260101-000000.log', 2026, 1, 1, 0, 0, 0);
  { And the name this application itself produces, so the writing half and
    the reading half cannot drift apart. }
  Check(MergedLogTimestamp(MergedLogPath(EncodeDate(2025, 12, 31) +
    EncodeTime(23, 59, 59, 0)), When) and
    (Abs(When - EncodeDate(2025, 12, 31) -
      EncodeTime(23, 59, 59, 0)) < 1 / 86400000),
    'A name this unit wrote was not read back by it');

  CheckRefused('LetsAssist-session.log', 'This machine''s own log');
  CheckRefused('LetsAssist-peer-session.log', 'The other machine''s log');
  CheckRefused('LetsAssist-merged-20260904-121552.txt',
    'A file with another extension');
  CheckRefused('LetsAssist-merged-2026090-121552.log', 'A short timestamp');
  CheckRefused('LetsAssist-merged-20260904_121552.log',
    'A timestamp with the wrong separator');
  CheckRefused('LetsAssist-merged-2026xx04-121552.log',
    'A timestamp with letters in it');
  CheckRefused('notes about the 20260904-121552 session.log',
    'Somebody''s own file');
  CheckRefused('', 'An empty name');
  { A moment that never existed. Somebody renaming a file by hand is the
    likely author, and a sweep must not date what it cannot date. }
  CheckRefused('LetsAssist-merged-20260231-121552.log',
    'The thirty-first of February');
  CheckRefused('LetsAssist-merged-20260904-251552.log', 'An hour of 25');
  CheckRefused('LetsAssist-merged-20260904-126152.log', 'A minute of 61');
  WriteLn('Merged log names: OK');
end;

{ What the sweep decides, decided without a disk and without waiting thirty
  days for it to become true. }
procedure TestExpiry;
const
  NOW_TEXT = '2026-09-04 12:00:00';
var
  Expired: TLogFileNames;
  Names: array of string;
  Present: TDateTime;

  function Named(ADaysAgo: Double): string;
  begin
    Result := MergedLogPath(Present - ADaysAgo);
  end;

begin
  Present := EncodeDate(2026, 9, 4) + EncodeTime(12, 0, 0, 0);

  Check(not MergedLogHasExpired(Named(0), Present), 'A file written now went');
  Check(not MergedLogHasExpired(Named(29), Present),
    'A file of twenty-nine days went');
  { The boundary falls on the side of keeping. }
  Check(not MergedLogHasExpired(Named(30), Present),
    'A file of exactly thirty days went');
  Check(MergedLogHasExpired(Named(30.5), Present),
    'A file older than thirty days was kept');
  Check(MergedLogHasExpired(Named(365), Present),
    'A file of a year was kept');

  { A file from the future is not old. A clock set wrong, or a file copied
    from a machine in another timezone, must not be swept because of it. }
  Check(not MergedLogHasExpired(Named(-1), Present),
    'A file dated tomorrow was swept');

  { And the whole directory at once, including things that are not ours. }
  Names := nil;
  SetLength(Names, 6);
  Names[0] := Named(0);
  Names[1] := Named(31);
  Names[2] := Named(400);
  Names[3] := LetsAssistLogDirectory + 'LetsAssist-session.log';
  Names[4] := LetsAssistLogDirectory + 'a note I left here.txt';
  Names[5] := Named(15);
  Expired := ExpiredMergedLogs(Names, Present);
  Check(Length(Expired) = 2, Format('The sweep chose %d files rather than 2',
    [Length(Expired)]));
  Check((Expired[0] = Names[1]) and (Expired[1] = Names[2]),
    'The sweep chose the wrong files');

  { Nothing to do is an answer, not an empty case to be careful of. }
  SetLength(Names, 0);
  Check(Length(ExpiredMergedLogs(Names, Present)) = 0,
    'The sweep found something in an empty directory');
  WriteLn('Merged log expiry: OK');
end;

{ And the same decision against a real directory, because a pure function that
  agrees with itself is not yet a sweep. }
procedure TestOnDisk;
var
  Directory: string;
  Found: TStringList;
  Index: Integer;
  Search: TSearchRec;
  Survivors: Integer;
begin
  Directory := IncludeTrailingPathDelimiter(
    IncludeTrailingPathDelimiter(GetTempDir) +
    'LetsAssistLogSweep' + IntToStr(GetProcessID));
  Check(EnsureDirectory(Directory), 'The test directory was not created');
  Check(DirectoryExists(Directory), 'The test directory is not there');
  { Asking twice is not a failure. }
  Check(EnsureDirectory(Directory),
    'An existing directory was reported as a failure');
  Found := TStringList.Create;
  try
    { Two that should go, one that should stay, and one that is not ours. }
    Found.Text := 'x';
    Found.SaveToFile(Directory + 'LetsAssist-merged-20250101-000000.log');
    Found.SaveToFile(Directory + 'LetsAssist-merged-20250102-000000.log');
    Found.SaveToFile(Directory + MERGED_LOG_PREFIX +
      FormatDateTime(MERGED_LOG_TIMESTAMP_FORMAT, Now) + MERGED_LOG_SUFFIX);
    Found.SaveToFile(Directory + 'something else.log');

    Found.Clear;
    if FindFirst(Directory + '*', faAnyFile, Search) = 0 then
      try
        repeat
          if (Search.Attr and faDirectory) = 0 then
            Found.Add(Directory + Search.Name);
        until FindNext(Search) <> 0;
      finally
        FindClose(Search);
      end;
    Check(Found.Count = 4, Format('The directory holds %d files rather than 4',
      [Found.Count]));

    Survivors := Found.Count;
    for Index := 0 to Found.Count - 1 do
      if MergedLogHasExpired(Found[Index], Now) then
      begin
        Check(DeleteFile(Found[Index]),
          'An expired file could not be deleted: ' + Found[Index]);
        Dec(Survivors);
      end;
    Check(Survivors = 2, Format('%d files survived rather than 2',
      [Survivors]));
    Check(FileExists(Directory + 'something else.log'),
      'The sweep deleted a file it did not write');
  finally
    Found.Free;
    { Whatever the outcome, nothing of this is left behind. }
    if FindFirst(Directory + '*', faAnyFile, Search) = 0 then
      try
        repeat
          if (Search.Attr and faDirectory) = 0 then
            DeleteFile(Directory + Search.Name);
        until FindNext(Search) <> 0;
      finally
        FindClose(Search);
      end;
    RemoveDir(Directory);
  end;
  WriteLn('Merged log sweep on disk: OK');
end;

begin
  try
    TestDirectories;
    TestNames;
    TestExpiry;
    TestOnDisk;
    WriteLn('LetsAssist log path and retention tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
