unit LetsAssistLogPaths;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TLogFileNames = array of string;

{ Where this application's files live, and which of them are worth keeping.

  The logs used to be written beside the executable. That is the wrong place
  for a file a program writes to while it runs: it is often read-only, it is
  shared between every user of the machine, and an installation directory is
  not somewhere a person looks for the record of a session.

  Two kinds of file, and they are kept apart on purpose. The two working
  files - this machine's own log and the lines the other machine sent - are
  live: written continuously, cumulative, and meaningful only until the
  session they describe has been folded into a merged file. They sit in the
  data directory, beside the other things this application remembers. The
  merged files are the finished record, one per session, and they have a
  directory of their own that holds nothing else at any moment. }

const
  { What the merged files are called. The timestamp is in the name and not
    only in the file's date, so that the record survives being copied,
    attached to a message, or restored from a backup - all of which rewrite
    the date and none of which rewrite the name. }
  MERGED_LOG_PREFIX = 'LetsAssist-merged-';
  MERGED_LOG_SUFFIX = '.log';
  MERGED_LOG_TIMESTAMP_FORMAT = 'yyyymmdd-hhnnss';
  MERGED_LOG_MAX_AGE_DAYS = 30;

{ %LOCALAPPDATA%\LetsAssist\, or the platform's own answer where that
  variable means nothing. Ends with a separator. }
function LetsAssistDataDirectory: string;

{ %LOCALAPPDATA%\LetsAssist\Logs\. Ends with a separator. }
function LetsAssistLogDirectory: string;

{ This machine's own log and the other machine's lines. Both live in the data
  directory rather than the log directory, because they are working files
  that are deleted once a merged file exists. }
function SessionLogPath: string;
function PeerLogPath: string;
function NewApplicationLogPath: string;
function PruneDiagnosticLogs(const ADataRoot, AActiveFile, AApplicationFile: string;
  ANow: TDateTime): Integer;

{ A merged file named for the moment it covers. }
function MergedLogPath(AWhen: TDateTime): string;

{ Creates a directory if it is not there. False rather than an exception: a
  log that cannot be written is not a reason for a session to fail. }
function EnsureDirectory(const APath: string): Boolean;

{ When a merged file's name says it was written, read from the name alone.

  False for anything this did not name. That is the whole safety of the
  sweep below: a file whose age cannot be established from its own name is
  never a candidate for deletion, so a directory that has acquired something
  else - a note, a copy somebody renamed, a file from a future version - is
  left alone rather than tidied away. }
function MergedLogTimestamp(const AFileName: string;
  out AWhen: TDateTime): Boolean;

{ Whether a merged file has outlived its keeping.

  Older than the age, not older than or equal to it, so a file written
  exactly thirty days ago is still kept. The boundary has to fall somewhere
  and it falls on the side of keeping. }
function MergedLogHasExpired(const AFileName: string; ANow: TDateTime;
  AMaxAgeDays: Integer = MERGED_LOG_MAX_AGE_DAYS): Boolean;

{ Which of these names should go. Pure, so that what the sweep decides can be
  tested without a disk and without waiting thirty days. }
function ExpiredMergedLogs(const ANames: array of string; ANow: TDateTime;
  AMaxAgeDays: Integer = MERGED_LOG_MAX_AGE_DAYS): TLogFileNames;

implementation

function NewApplicationLogPath: string;
var G: TGUID; ID: string;
begin
  CreateGUID(G);
  ID := StringReplace(GUIDToString(G), '-', '', [rfReplaceAll]);
  Result := LetsAssistLogDirectory + 'LetsAssist-application-' +
    FormatDateTime('yyyymmdd-hhnnss', Now) + '-' + Copy(ID, 2, 32) + '.log';
end;

function PruneDiagnosticLogs(const ADataRoot, AActiveFile, AApplicationFile: string;
  ANow: TDateTime): Integer;
var Root: string;
  procedure Sweep(const Directory: string; Kind: Integer);
  var Search: TSearchRec; Path, Name, Ext, Stem: string; Owned: Boolean;
    I: Integer;
  begin
    if FindFirst(Directory + '*', faAnyFile, Search) <> 0 then Exit;
    try
      repeat
        if (Search.Attr and (faDirectory or faSymLink)) <> 0 then Continue;
        Name := Search.Name; Ext := ExtractFileExt(Name);
        Owned := False;
        case Kind of
          0: Owned := (Name = 'LetsAssist-session.log') or
            (Name = 'LetsAssist-peer-session.log') or
            (Name = 'LetsAssist-session-peer.log') or
            (Name = 'security-events-v1.log') or
            (Name = 'security-events-v1.log.previous');
          1: Owned := ((Copy(Name, 1, 18) = 'LetsAssist-merged-') or
            (Copy(Name, 1, 19) = 'LetsAssist-session-') or
            (Copy(Name, 1, 23) = 'LetsAssist-application-')) and
            ((Ext = '.log') or (Ext = '.manifest') or (Ext = '.tmp'));
          2, 3: begin
            Stem := Copy(Name, 1, 32);
            Owned := (Length(Name) > 32) and (Name[33] = '.');
            for I := 1 to Length(Stem) do
              if not (Stem[I] in ['0'..'9', 'A'..'F']) then Owned := False;
            Owned := Owned and ((Ext = '.log') or (Ext = '.verified') or
              (Ext = '.corrupt') or (Ext = '.txt') or (Ext = '.tmp'));
          end;
        end;
        Path := Directory + Name;
        if Owned and not SameFileName(ExpandFileName(Path), ExpandFileName(AActiveFile)) and
          not SameFileName(ExpandFileName(Path), ExpandFileName(AApplicationFile)) and
          (ANow - FileDateToDateTime(Search.Time) > 30) then
          if DeleteFile(Path) then Inc(Result);
      until FindNext(Search) <> 0;
    finally FindClose(Search); end;
  end;
begin
  Result := 0;
  Root := IncludeTrailingPathDelimiter(ExpandFileName(ADataRoot));
  Sweep(Root, 0);
  Sweep(Root + 'Logs' + DirectorySeparator, 1);
  Sweep(Root + 'LogArchive' + DirectorySeparator + 'received' + DirectorySeparator, 2);
  Sweep(Root + 'LogArchive' + DirectorySeparator + 'acks' + DirectorySeparator, 3);
end;

function LetsAssistDataDirectory: string;
var
  Directory: string;
begin
  {$ifdef darwin}
  Directory := IncludeTrailingPathDelimiter(GetUserDir) + 'Library' +
    DirectorySeparator + 'Application Support';
  {$else}
  {$ifdef linux}
  Directory := GetEnvironmentVariable('XDG_DATA_HOME');
  if (Directory = '') or (Directory[1] <> DirectorySeparator) then
    Directory := IncludeTrailingPathDelimiter(GetUserDir) + '.local' + DirectorySeparator + 'share';
  {$else}
  Directory := GetEnvironmentVariable('LOCALAPPDATA');
  if Directory = '' then
    Directory := GetAppConfigDir(False);
  {$endif}
  {$endif}
  Result := IncludeTrailingPathDelimiter(
    IncludeTrailingPathDelimiter(Directory) + 'LetsAssist');
end;

function LetsAssistLogDirectory: string;
begin
  Result := IncludeTrailingPathDelimiter(LetsAssistDataDirectory + 'Logs');
end;

function SessionLogPath: string;
begin
  Result := LetsAssistDataDirectory + 'LetsAssist-session.log';
end;

function PeerLogPath: string;
begin
  Result := LetsAssistDataDirectory + 'LetsAssist-peer-session.log';
end;

function MergedLogPath(AWhen: TDateTime): string;
begin
  Result := LetsAssistLogDirectory + MERGED_LOG_PREFIX +
    FormatDateTime(MERGED_LOG_TIMESTAMP_FORMAT, AWhen) + MERGED_LOG_SUFFIX;
end;

function EnsureDirectory(const APath: string): Boolean;
begin
  Result := False;
  if APath = '' then
    Exit;
  try
    Result := DirectoryExists(APath) or ForceDirectories(APath);
  except
    on E: Exception do
      Result := False;
  end;
end;

function MergedLogTimestamp(const AFileName: string;
  out AWhen: TDateTime): Boolean;
var
  Day: Word;
  Hour: Word;
  Minute: Word;
  Month: Word;
  Name: string;
  Second: Word;
  Stamp: string;
  TimeOfDay: TDateTime;
  Year: Word;

  { A fixed run of digits from the stamp, read as a number. Fixed width on
    purpose: this application writes the name in one format, and something
    that merely resembles it is not one of ours. }
  function Digits(AStart, ALength: Integer; out ANumber: Word): Boolean;
  var
    Index: Integer;
    Value: LongInt;
    Text: string;
  begin
    Result := False;
    ANumber := 0;
    Text := Copy(Stamp, AStart, ALength);
    if Length(Text) <> ALength then
      Exit;
    for Index := 1 to Length(Text) do
      if not (Text[Index] in ['0'..'9']) then
        Exit;
    if not TryStrToInt(Text, Value) then
      Exit;
    ANumber := Word(Value);
    Result := True;
  end;

begin
  AWhen := 0;
  Result := False;
  Name := ExtractFileName(AFileName);
  if Length(Name) <> Length(MERGED_LOG_PREFIX) + 15 +
    Length(MERGED_LOG_SUFFIX) then
    Exit;
  if Copy(Name, 1, Length(MERGED_LOG_PREFIX)) <> MERGED_LOG_PREFIX then
    Exit;
  if not SameText(Copy(Name, Length(Name) - Length(MERGED_LOG_SUFFIX) + 1,
    Length(MERGED_LOG_SUFFIX)), MERGED_LOG_SUFFIX) then
    Exit;
  { yyyymmdd-hhnnss, and the separator has to be where it belongs. }
  Stamp := Copy(Name, Length(MERGED_LOG_PREFIX) + 1, 15);
  if Stamp[9] <> '-' then
    Exit;
  if not Digits(1, 4, Year) then Exit;
  if not Digits(5, 2, Month) then Exit;
  if not Digits(7, 2, Day) then Exit;
  if not Digits(10, 2, Hour) then Exit;
  if not Digits(12, 2, Minute) then Exit;
  if not Digits(14, 2, Second) then Exit;
  { A date this application could not have written - the thirty-first of
    February, an hour of 24 - is not one of ours either, and the encoders
    answer that without raising. }
  Result := TryEncodeDate(Year, Month, Day, AWhen) and
    TryEncodeTime(Hour, Minute, Second, 0, TimeOfDay);
  if Result then
    AWhen := AWhen + TimeOfDay
  else
    AWhen := 0;
end;

function MergedLogHasExpired(const AFileName: string; ANow: TDateTime;
  AMaxAgeDays: Integer): Boolean;
var
  When: TDateTime;
begin
  Result := MergedLogTimestamp(AFileName, When) and
    (ANow - When > AMaxAgeDays);
end;

function ExpiredMergedLogs(const ANames: array of string; ANow: TDateTime;
  AMaxAgeDays: Integer): TLogFileNames;
var
  Count: Integer;
  Index: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ANames));
  Count := 0;
  for Index := 0 to High(ANames) do
    if MergedLogHasExpired(ANames[Index], ANow, AMaxAgeDays) then
    begin
      Result[Count] := ANames[Index];
      Inc(Count);
    end;
  SetLength(Result, Count);
end;

end.
