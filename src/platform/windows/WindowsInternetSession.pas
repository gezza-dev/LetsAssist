Unit WindowsInternetSession;
{$mode objfpc}{$H+}

Interface

Uses SysUtils,LetsAssistCrypto,LetsAssistRendezvousClient,LetsAssistRendezvousIntf,
LetsAssistInternetSession,LetsAssistPublicReceiver,LetsAssistAuthenticationThrottle;

Type
  TWindowsInternetSession = Class(TInternetSession)
    Private FSettingsPath,FStatePath: string;
    Protected
      Procedure LoadConfiguration(out Config:TInternetConfig);
      override;
      Function CreateHTTP(Cleanup:Boolean): IRendezvousTransport;
      override;
      Function PrepareState(Persistent:Boolean;out ConfigPath:String): string;
      override;
      Procedure CleanupState;
      override;
    Public
      constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
                         Const ID,LocalID,LocalName,Relays,SettingsPath:String);
  End;
  TWindowsPublicReceiver = Class(TPublicReceiverSession)
    Private FStatePath: string;
    Protected
      Procedure CleanupState;
      override;
    Public
      constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
                         Throttle:TAuthenticationThrottle;Const ID,Address,LocalName,Password,Relays
                         :String;Port:Word);
  End;
Function CreateWindowsPublicTransport: IRendezvousTransport;

Implementation

Uses WindowsWinHttpTransport,WindowsNetBirdSettings,LetsAssistInternetBootstrap,
LetsAssistVersion;
Function CreateWindowsPublicTransport: IRendezvousTransport;
Begin
  Result := TWindowsWinHttpTransport.Create('LetsAssist/'+LETSASSIST_VERSION,False,16384,5000);
End;
constructor TWindowsInternetSession.Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
                                           Const ID,LocalID,LocalName,Relays,SettingsPath:String);
Begin
  FSettingsPath := SettingsPath;
  inherited Create(Crypto,Signer,ExtractFilePath(ParamStr(0))+'LetsAssistNetBird.dll',
  ID,LocalID,LocalName,Relays,@CreateWindowsPublicTransport,@CreateWindowsPublicTransport);
End;
Procedure TWindowsInternetSession.LoadConfiguration(out Config:TInternetConfig);

Var S: TNetBirdSettings;
  Store: TWindowsNetBirdSettings;
  Found: Boolean;
Begin
  S := Default(TNetBirdSettings);
  Store := TWindowsNetBirdSettings.Create(FSettingsPath);
  Try
    Found := Store.Load(S);
    Config := SelectInternetCredential(Found,S.Preferred=ncPersonalAccessToken,
              S.ManagementUrl,S.PersonalAccessToken,S.SetupKey);
  Finally
    Store.Free;
    SecureClearString(S.PersonalAccessToken);
    SecureClearString(S.SetupKey);
End;
End;
Function TWindowsInternetSession.CreateHTTP(Cleanup:Boolean): IRendezvousTransport;

Var Timeout: Integer;
Begin
  If Cleanup Then Timeout := 5000
  Else Timeout := 15000;
  Result := TWindowsWinHttpTransport.Create('LetsAssist/'+LETSASSIST_VERSION,False,1048576,Timeout);
End;
Function TWindowsInternetSession.PrepareState(Persistent:Boolean;out ConfigPath:String): string;

Var Directory: string;
Begin
  Directory := ExtractFilePath(FSettingsPath);
  If (Directory<>'') And Not ForceDirectories(Directory) Then
    raise Exception.Create('The private network state could not be stored');
  If Persistent Then
    Begin
      ConfigPath := Directory+'netbird-config.json';
      Result := Directory+'netbird-state.json';
    End
  Else
    Begin
      ConfigPath := '';
      FStatePath := IncludeTrailingPathDelimiter(GetTempDir)+
                    Format('letsassist-netbird-%d-%s.json',[GetProcessID,IntToHex(GetTickCount64,16)
                    ]);
      Result := FStatePath;
    End;
End;
Procedure TWindowsInternetSession.CleanupState;
Begin
  If FStatePath<>'' Then DeleteFile(FStatePath);
End;
constructor TWindowsPublicReceiver.Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
                                          Throttle:TAuthenticationThrottle;Const ID,Address,
                                          LocalName,Password,Relays:String;Port:Word);
Begin
  FStatePath := IncludeTrailingPathDelimiter(GetTempDir)+
                Format('letsassist-receiver-%d-%s.json',[GetProcessID,IntToHex(GetTickCount64,16)]);
  inherited Create(Crypto,Signer,Throttle,ID,Address,LocalName,Password,Relays,
                   ExtractFilePath(ParamStr(0))+'LetsAssistNetBird.dll',FStatePath,Port,
  @CreateWindowsPublicTransport,@CreateWindowsPublicTransport);
End;
Procedure TWindowsPublicReceiver.CleanupState;
Begin
  DeleteFile(FStatePath);
End;
End.
