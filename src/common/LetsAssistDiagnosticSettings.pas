unit LetsAssistDiagnosticSettings;

{$mode objfpc}{$H+}

interface

uses SysUtils;

function LoadDiagnosticSharing(const FileName: string): Boolean;
procedure SaveDiagnosticSharing(const FileName: string; Enabled: Boolean);

implementation
uses LetsAssistSettingsStore, Classes {$IFDEF WINDOWS}, Windows{$ENDIF};

function LoadDiagnosticSharing(const FileName: string): Boolean;
var Lines: TStringList; Stream: TFileStream;
begin
  Result := False;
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
    if Lines.Count = 1 then
      Result := Lines[0] = 'enabled';
  finally Lines.Free; end;
end;

procedure SaveDiagnosticSharing(const FileName: string; Enabled: Boolean);
var Lines: TStringList; TempName: string; ID: TGUID;
begin

  if not ForceDirectories(ExtractFileDir(FileName)) then
    raise EInOutError.Create('Cannot create the settings directory.');
  CreateGUID(ID);
  TempName := FileName + '.' + GUIDToString(ID) + '.tmp';
  Lines := TStringList.Create;
  try
    if Enabled then Lines.Add('enabled') else Lines.Add('disabled');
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
