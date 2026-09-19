unit LetsAssistRecentTargets;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils;
const RECENT_TARGET_LIMIT = 10;
procedure RememberTarget(Items: TStrings; const Target: string);
procedure LoadRecentTargets(const FileName: string; Items: TStrings);
procedure SaveRecentTargets(const FileName: string; Items: TStrings);
implementation
uses LetsAssistSettingsStore {$IFDEF WINDOWS}, Windows{$ENDIF};
function CleanTarget(const Value: string): string;
var I, Digits: Integer; OnlyDigits: Boolean;
begin
  Result := Trim(Value);
  if (Length(Result) > 512) then Exit('');
  Digits := 0; OnlyDigits := True;
  for I := 1 to Length(Result) do
  begin
    if Ord(Result[I]) < 32 then Exit('');
    if Result[I] in ['0'..'9'] then Inc(Digits)
    else if Result[I] <> ' ' then OnlyDigits := False;
  end;
  if OnlyDigits and (Digits in [9,12]) then
    Result := StringReplace(Result, ' ', '', [rfReplaceAll]);
end;
procedure RememberTarget(Items: TStrings; const Target: string);
var Value: string; I: Integer;
begin
  Value := CleanTarget(Target);
  if Value = '' then Exit;
  for I := Items.Count-1 downto 0 do
    if SameText(CleanTarget(Items[I]), Value) then Items.Delete(I);
  Items.Insert(0, Value);
  while Items.Count > RECENT_TARGET_LIMIT do Items.Delete(Items.Count-1);
end;
procedure LoadRecentTargets(const FileName: string; Items: TStrings);
var Lines: TStringList; Stream: TFileStream; I: Integer;
begin
  Items.Clear;
  if not SettingsExist(FileName) then Exit;
  Lines := TStringList.Create;
  try
    if UnifiedSettings(FileName) then ReadSettings(FileName, Lines)
    else begin
    Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
    try
      if Stream.Size > 65536 then Exit;
      Lines.LoadFromStream(Stream);
    finally Stream.Free; end;
    end;
    for I := Lines.Count-1 downto 0 do RememberTarget(Items, Lines[I]);
  finally Lines.Free; end;
end;
procedure SaveRecentTargets(const FileName: string; Items: TStrings);
var Lines: TStringList; TempName: string; ID: TGUID; I: Integer;
begin
  if not ForceDirectories(ExtractFileDir(FileName)) then
    raise EInOutError.Create('Cannot create recent connections directory');
  CreateGUID(ID); TempName := FileName + '.' + GUIDToString(ID) + '.tmp';
  Lines := TStringList.Create;
  try
    for I := Items.Count-1 downto 0 do RememberTarget(Lines, Items[I]);
    if UnifiedSettings(FileName) then
    begin WriteSettings(FileName, Lines); Exit; end;
    Lines.SaveToFile(TempName);
    {$IFDEF WINDOWS}
    if not MoveFileExW(PWideChar(UTF8Decode(TempName)), PWideChar(UTF8Decode(FileName)),
      MOVEFILE_REPLACE_EXISTING or $00000008 { MOVEFILE_WRITE_THROUGH }) then
      RaiseLastOSError;
    {$ELSE}
    if not RenameFile(TempName, FileName) then RaiseLastOSError;
    {$ENDIF}
  finally
    if FileExists(TempName) then SysUtils.DeleteFile(TempName);
    Lines.Free;
  end;
end;
end.
