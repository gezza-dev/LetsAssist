unit LetsAssistListeningPort;

{$mode objfpc}{$H+}

interface

uses SysUtils;

const DEFAULT_LETSASSIST_PORT = 45820;

function TryParseListeningPort(const Text: string; out Port: Word): Boolean;
function LoadListeningPort(const FileName: string): Word;
procedure SaveListeningPort(const FileName: string; Port: Word);

implementation
uses LetsAssistSettingsStore, Classes {$IFDEF WINDOWS}, Windows{$ENDIF};

function TryParseListeningPort(const Text: string; out Port: Word): Boolean;
var Value: string; Number, I: Integer;
begin
  Port := 0;
  Value := Trim(Text);
  Result := False;
  if (Length(Value) = 0) or (Length(Value) > 5) then Exit;
  for I := 1 to Length(Value) do
    if not (Value[I] in ['0'..'9']) then Exit;
  if not TryStrToInt(Value, Number) then Exit;
  if (Number < 1) or (Number > 65535) then Exit;
  Port := Number;
  Result := True;
end;

function LoadListeningPort(const FileName: string): Word;
var Lines: TStringList; Stream: TFileStream; Port: Word;
begin
  Result := DEFAULT_LETSASSIST_PORT;
  if not SettingsExist(FileName) then Exit;
  Lines := TStringList.Create;
  try
    if UnifiedSettings(FileName) then ReadSettings(FileName, Lines)
    else begin
    Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
    try
      if Stream.Size > 64 then Exit;
      Lines.LoadFromStream(Stream);
    finally Stream.Free; end;
    end;
    if (Lines.Count = 1) and TryParseListeningPort(Lines[0], Port) then
      Result := Port;
  finally Lines.Free; end;
end;

procedure SaveListeningPort(const FileName: string; Port: Word);
var Lines: TStringList; TempName: string; ID: TGUID;
begin
  if Port = 0 then raise EConvertError.Create('Enter a port from 1 to 65535.');
  if not ForceDirectories(ExtractFileDir(FileName)) then
    raise EInOutError.Create('Cannot create the settings directory.');
  CreateGUID(ID);
  TempName := FileName + '.' + GUIDToString(ID) + '.tmp';
  Lines := TStringList.Create;
  try
    Lines.Add(IntToStr(Port));
    if UnifiedSettings(FileName) then
    begin WriteSettings(FileName, Lines); Exit; end;
    Lines.SaveToFile(TempName);
    {$IFDEF WINDOWS}
    if not MoveFileExW(PWideChar(UTF8Decode(TempName)), PWideChar(UTF8Decode(FileName)),
      MOVEFILE_REPLACE_EXISTING or $00000008) then RaiseLastOSError;
    {$ELSE}
    if not RenameFile(TempName, FileName) then RaiseLastOSError;
    {$ENDIF}
  finally
    if FileExists(TempName) then SysUtils.DeleteFile(TempName);
    Lines.Free;
  end;
end;

end.
