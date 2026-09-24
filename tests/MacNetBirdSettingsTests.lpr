program MacNetBirdSettingsTests;
{$mode objfpc}{$H+}
uses SysUtils,MacNetBirdSettings;
procedure Check(V:Boolean;const Why:string);
begin if not V then raise Exception.Create(Why);end;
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
    for URL in ['http://example.com','https://user:password@example.com','https://example.com/?token=x','https://example.com/#secret','https://example.com'+#10] do begin
      Failed:=False;A.ManagementURL:=URL;
      try ValidateMacNetBirdConfig(A);except Failed:=True;end;
      Check(Failed,'Invalid management URL accepted');
    end;
    A.ManagementURL:='';A.Secret:='dummy'+#13#10+'Header: injected';Failed:=False;
    try ValidateMacNetBirdConfig(A);except Failed:=True;end;
    Check(Failed,'Credential header injection accepted');
    A.Secret:='dummy-token-not-a-real-credential';
    Store:=TMacNetBirdSettings.Create(ParamStr(1),'test-'+IntToStr(GetProcessID)+'-'+IntToHex(GetTickCount64,16));
    try
      Failed:=False;try Store.Save(A);except Failed:=True;end;
      Check(Failed,'Save allowed without reading existing settings');
      Check(not Store.Load(B),'Isolated test account unexpectedly exists');
      try
        Store.Save(A);Check(Store.Load(B),'Keychain item missing after save');
        Check((B.Secret=A.Secret) and (B.ManagementURL=''),'Keychain round trip');
        A.Kind:=mcSetupKey;A.Secret:='dummy-setup-key';A.ManagementURL:='https://netbird.example.com';
        Store.Save(A);Check(Store.Load(B),'Keychain update lost item');
        Check((B.Secret=A.Secret) and (B.ManagementURL=A.ManagementURL) and (B.Kind=mcSetupKey),'Atomic settings update');
      finally Store.Delete;end;
      Check(not Store.Load(B),'Keychain removal failed');
    finally Store.Free;end;
    WriteLn('PASS: URL/credential validation, read-before-write, isolated Keychain create/read/update/delete');
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
