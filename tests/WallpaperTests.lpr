program WallpaperTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, WindowsDesktopWallpaper, LetsAssistSettingsStore;
type
  TFake = class(TInterfacedObject, IWallpaperBackend)
    Value, FailRestore, FailHide: Boolean;
    Changes: Integer;
    function Enabled: Boolean;
    procedure SetEnabled(V: Boolean);
  end;
function TFake.Enabled: Boolean; begin Result := Value; end;
procedure TFake.SetEnabled(V: Boolean);
begin
  if (V and FailRestore) or (not V and FailHide) then raise Exception.Create('fixture failure');
  Value := V; Inc(Changes);
end;
procedure Check(V: Boolean; const S: string);
begin if not V then raise Exception.Create(S); end;
var F: TFake; Backend: IWallpaperBackend; G: TDesktopWallpaperGuard;
  Dir: string; ID: TGUID; Lines: TStringList; Raised: Boolean;
begin
  CreateGUID(ID); Dir := 'artifacts/wallpaper-test-' + GUIDToString(ID);
  EnableUnifiedSettings(Dir);
  F := TFake.Create; Backend := F; F.Value := True;
  G := TDesktopWallpaperGuard.Create(Dir, Backend);
  G.Hide; G.Hide;
  Check(not F.Value and G.Hidden and (F.Changes = 1), 'Hide must be idempotent');
  G.Restore; Check(F.Value and not G.Hidden, 'Restore did not preserve original state'); G.Free;
  F.Value := False; F.Changes := 0;
  G := TDesktopWallpaperGuard.Create(Dir, Backend); G.Hide; G.Free;
  Check(not F.Value and (F.Changes = 0), 'Originally disabled wallpaper was changed');
  F.Value := True;
  G := TDesktopWallpaperGuard.Create(Dir, Backend); G.Hide;
  F.FailRestore := True; G.Free;
  Check(not F.Value, 'Fixture did not simulate failed shutdown');
  F.FailRestore := False;
  G := TDesktopWallpaperGuard.Create(Dir, Backend);
  Check(F.Value and not G.Hidden, 'Recovery journal not honored at startup'); G.Free;
  G := TDesktopWallpaperGuard.Create(Dir, Backend); F.FailHide := True; Raised := False;
  try G.Hide; except Raised := True; end;
  Check(Raised and not G.Hidden, 'Failed hide was reported as successful');
  F.FailHide := False; G.Free;
  Lines := TStringList.Create;
  try ReadSettings(Dir + '/wallpaper-recovery.txt', Lines);
    Check((Lines.Count = 1) and SameText(Lines[0], 'False'), 'Recovery journal not cleared');
  finally Lines.Free; end;
  Check(FileExists(Dir + '/settings.json') and not FileExists(Dir + '/wallpaper-recovery.txt'), 'Recovery did not use unified JSON');
  Backend := nil;
  if ParamStr(1) = '--native-probe' then
  begin Backend := CreateSystemWallpaperBackend; WriteLn('Native wallpaper enabled: ', Backend.Enabled); Backend := nil; end;
  WriteLn('PASS wallpaper: original enabled/disabled, idempotence, restore, failure recovery, failed hide, unified journal.');
end.
