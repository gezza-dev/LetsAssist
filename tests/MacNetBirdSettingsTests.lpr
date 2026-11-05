program MacNetBirdSettingsTests;
{$mode objfpc}{$H+}
uses SysUtils,MacNetBirdSettings;
procedure Check(V:Boolean;const Why:string);
begin if not V then raise Exception.Create(Why);end;
const InvalidURLs:array[0..4] of string = ('http://example.com','https://user:password@example.com','https://example.com/?token=x','https://example.com/#secret','https://example.com'+#10);
var Store:TMacNetBirdSettings;A,B:TMacNetBirdConfig;Failed:Boolean;URL:string;
begin
  try
    A:=Default(TMacNetBirdConfig);A.Secret:='dummy-token-not-a-real-credential';
    A.ManagementURL:='https://netbird.example.com';
    B:=DecodeMacNetBirdConfig(EncodeMacNetBirdConfig(A));
    Check((B.Secret=A.Secret) and (B.ManagementURL=A.ManagementURL) and (B.Kind=mcToken),'Configuration round trip');
    A.OtherSecret:='dummy-secondary-credential';
    B:=DecodeMacNetBirdConfig(EncodeMacNetBirdConfig(A));
    Check((B.Secret=A.Secret) and (B.OtherSecret=A.OtherSecret),'Both original credential drafts round trip');
    A.Secret:='';B:=DecodeMacNetBirdConfig(EncodeMacNetBirdConfig(A));
    Check((B.Secret='') and (B.OtherSecret=A.OtherSecret),'Empty selected credential preserves alternative');
    A.Secret:='dummy-token-not-a-real-credential';A.OtherSecret:='bad'+#13;
    Failed:=False;try EncodeMacNetBirdConfig(A);except Failed:=True;end;
    Check(Failed,'Invalid alternate credential accepted');A.OtherSecret:='';
    for URL in InvalidURLs do begin
      Failed:=False;A.ManagementURL:=URL;
      try ValidateMacNetBirdConfig(A);except Failed:=True;end;
      Check(Failed,'Invalid fixture management URL accepted: '+URL);
    end;
    A.ManagementURL:='';A.Secret:='dummy'+#13#10+'Header: injected';Failed:=False;
    try ValidateMacNetBirdConfig(A);except Failed:=True;end;
    Check(Failed,'Credential header injection accepted');
    A.Secret:='dummy-token-not-a-real-credential';
    Store:=TMacNetBirdSettings.Create(ParamStr(1),'fixture-not-read');
    try
      Failed:=False;try Store.Save(A);except Failed:=True;end;
      Check(Failed,'Save allowed without reading existing settings');
      Failed:=False;try Store.Delete;except Failed:=True;end;
      Check(Failed,'Delete allowed without reading existing settings');
      { The native storage lifecycle is covered by MacUserVaultMigrationTests
        with an isolated archive and a synthetic legacy Keychain callback.
        Never create test records in the current user's real credential store. }
    finally Store.Free;end;
    WriteLn('PASS: URL/credential serialization/validation and read-before-write/delete; no production secret access');
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
