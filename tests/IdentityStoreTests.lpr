program IdentityStoreTests;

{$mode objfpc}{$H+}

uses
  Classes,
  LetsAssistIdentityStore,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

var
  DeviceId: string;
  DirectoryName: string;
  FileName: string;
  InvalidRejected: Boolean;
  Lines: TStringList;
  Store: TFileDeviceIdentityStore;
begin
  DirectoryName := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    'LetsAssistIdentityStoreTests-' + IntToStr(GetTickCount64);
  FileName := IncludeTrailingPathDelimiter(DirectoryName) + 'identity-v1.txt';
  Store := TFileDeviceIdentityStore.Create(FileName);
  try
    Check(not Store.Load(DeviceId), 'Missing identity was reported as present');
    Store.Save('123-456-789');
    Check(Store.Load(DeviceId), 'Stored identity was not found');
    Check(DeviceId = '123 456 789', 'Stored identity was not normalized');
    WriteLn('Persistent device identity reload: OK');
    DeleteFile(FileName);
    Lines := TStringList.Create;
    try
      Lines.Add('LETSASSIST-IDENTITY-1');
      Lines.Add('invalid');
      Lines.SaveToFile(FileName);
    finally
      Lines.Free;
    end;
    InvalidRejected := False;
    try
      Store.Load(DeviceId);
    except
      on E: ELetsAssistIdentityStore do
        InvalidRejected := True;
    end;
    Check(InvalidRejected, 'Invalid stored identity was accepted');
    WriteLn('Invalid stored device identity rejection: OK');
  finally
    Store.Free;
    DeleteFile(FileName);
    RemoveDir(DirectoryName);
  end;
  WriteLn('LetsAssist identity store tests: OK');
end.
