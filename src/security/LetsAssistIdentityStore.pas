unit LetsAssistIdentityStore;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  LetsAssistCrypto,
  SysUtils;

type
  ELetsAssistIdentityStore = class(Exception);

  TFileDeviceIdentityStore = class
  private
    FFileName: string;
  public
    constructor Create(const AFileName: string);
    function Load(out ADeviceId: string): Boolean;
    procedure Save(const ADeviceId: string);
  end;

implementation

const
  IDENTITY_FILE_HEADER = 'LETSASSIST-IDENTITY-1';

constructor TFileDeviceIdentityStore.Create(const AFileName: string);
begin
  inherited Create;
  if Trim(AFileName) = '' then
    raise ELetsAssistIdentityStore.Create('Identity file name is empty');
  FFileName := AFileName;
end;

function TFileDeviceIdentityStore.Load(out ADeviceId: string): Boolean;
var
  Lines: TStringList;
begin
  ADeviceId := '';
  if not FileExists(FFileName) then
    Exit(False);
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(FFileName);
    if (Lines.Count <> 2) or (Lines[0] <> IDENTITY_FILE_HEADER) then
      raise ELetsAssistIdentityStore.Create(
        'The local device identity file has an unsupported format');
    try
      ADeviceId := NormalizeDeviceId(Lines[1]);
    except
      on E: ELetsAssistCrypto do
        raise ELetsAssistIdentityStore.Create(
          'The local device identity file contains an invalid device ID');
    end;
    Result := True;
  finally
    Lines.Free;
  end;
end;

procedure TFileDeviceIdentityStore.Save(const ADeviceId: string);
var
  DirectoryName: string;
  Lines: TStringList;
  NormalizedId: string;
  TemporaryFileName: string;
begin
  NormalizedId := NormalizeDeviceId(ADeviceId);
  DirectoryName := ExtractFileDir(FFileName);
  if (DirectoryName <> '') and not ForceDirectories(DirectoryName) then
    raise ELetsAssistIdentityStore.CreateFmt(
      'Unable to create the local identity directory: %s', [DirectoryName]);
  TemporaryFileName := FFileName + '.tmp';
  Lines := TStringList.Create;
  try
    Lines.Add(IDENTITY_FILE_HEADER);
    Lines.Add(NormalizedId);
    Lines.SaveToFile(TemporaryFileName);
  finally
    Lines.Free;
  end;
  if FileExists(FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ELetsAssistIdentityStore.Create(
      'The local device identity already exists');
  end;
  if not RenameFile(TemporaryFileName, FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ELetsAssistIdentityStore.Create(
      'Unable to store the local device identity');
  end;
end;

end.
