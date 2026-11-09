unit SettingsPanel;
{$mode objfpc}{$H+}
interface
uses Classes, Controls, ExtCtrls, Forms, Graphics, StdCtrls, SysUtils,
  LetsAssistStrings, LetsAssistListeningPort, WindowsNetBirdSettings, GuiLayout, LetsAssistProxySettings;
type
  TSystemProxyDetection=class(TThread)
  protected
    procedure Execute;override;
  public
    ProxyURL,Failure:string;
  end;
  TSettingsPage = (spGeneral, spNetwork, spProxy, spNostrRelays, spDiagnostics
    {$IFDEF DARWIN},spPermissions{$ENDIF});
  TLetsAssistSettingsPanel = class(TComponent)
  private
    FView: TPanel;
    FDiagnosticsButton, FSavePortButton, FSaveButton, FVerifyButton: TButton;
    FDiagnosticsPage, FGeneralPage, FNetworkPage: TScrollBox;
    FListeningPortEdit, FManagementEdit, FCredentialEdit: TEdit;
    FPortStatus, FStatusLabel, FMethodDescription, FNetBirdCredentialLink: TLabel;
    FFooter: TPanel;
    FMenu: TListBox;
    FMethodToken, FMethodSetupKey: TRadioButton;
    FUpdatingMethod: Boolean;
    FProxyDirect, FProxySystem, FProxyManual: TRadioButton;
    FProxyHost, FProxyPort, FProxyUser, FProxyPassword: TEdit;
    FProxyType: TComboBox;
    FProxyVerifyCertificate:TCheckBox;
    FProxyStatus: TLabel;
    FCustomRelays:TMemo;FRelayStatus:TLabel;
    FOnRelaysSaving,FOnRelaysSaved:TNotifyEvent;
    procedure SaveRelaysClicked(Sender:TObject);


  private
    FProxyDraft:TProxySettings;
    FManualDrafts:array[TProxyType] of TProxySettings;
    FShownProxyType:TProxyType;
    FShownSystem,FShownDirect,FUpdatingProxy,FSystemDetected:Boolean;
    FDetectedProxy:string;
    FDetection:TSystemProxyDetection;
    FDetectionTimer:TTimer;
    procedure StashProxy;
    procedure DisplayProxy;
    procedure DetectProxy;
    procedure DetectionTick(Sender:TObject);
    procedure ProxyChanged(Sender: TObject);
    procedure ProxyLabelClicked(Sender: TObject);
    procedure SaveProxyClicked(Sender: TObject);
  private
    FSettings: TWindowsNetBirdSettings;
    FNetworkLoaded, FNetworkAttempted, FProxyPageActive, FChangingPage: Boolean;
    FManualCredentialsLoaded: array[TProxyType] of Boolean;
    FSystemCredentialsLoaded: Boolean;
    procedure LoadNetworkPage;
    procedure LoadShownProxyCredential;
  private
    FOnShowDiagnostics, FOnVerifyToken, FOnProxySaving, FOnProxySaved: TNotifyEvent;
    FSetupKeyValue, FTokenValue: string;
    FShownCredential: TNetBirdCredential;
    procedure SavePortClicked(ASender: TObject);
    procedure DiagnosticsClicked(ASender: TObject);
    procedure MenuChanged(ASender: TObject; AUser: Boolean);
    procedure MethodChanged(ASender: TObject);
    procedure MethodLabelClicked(ASender: TObject);
    procedure CheckCaptionClicked(ASender: TObject);
    procedure StashShownCredential;
    procedure ShowCredential(AValue: TNetBirdCredential);
    procedure OpenNetBirdCredential(Sender: TObject);
    procedure SaveClicked(ASender: TObject);
    procedure VerifyClicked(ASender: TObject);
    function GetVisible: Boolean;
    procedure SetVisible(AValue: Boolean);
    procedure BringToFront;
  public
    constructor CreateBound(AOwner: TComponent; AView: TPanel);
    destructor Destroy; override;
    procedure ShowPage(APage: TSettingsPage);
    function CurrentSettings: TNetBirdSettings;
    procedure ReportStatus(const AText: string);
    property Visible: Boolean read GetVisible write SetVisible;
    property OnRelaysSaving:TNotifyEvent read FOnRelaysSaving write FOnRelaysSaving;
    property OnRelaysSaved:TNotifyEvent read FOnRelaysSaved write FOnRelaysSaved;
    property OnProxySaving:TNotifyEvent read FOnProxySaving write FOnProxySaving;
    property OnProxySaved:TNotifyEvent read FOnProxySaved write FOnProxySaved;
    property OnShowDiagnostics: TNotifyEvent read FOnShowDiagnostics write FOnShowDiagnostics;
    property OnVerifyToken: TNotifyEvent read FOnVerifyToken write FOnVerifyToken;
  end;
function NetBirdSettingsPath: string;
function ListeningPortSettingsPath: string;
{$IFDEF LETSASSIST_TEST_ACCESS}
var SystemProxyDetectionTestEnabled:Boolean;SystemProxyDetectionTestURL:string;
    SettingsDirectoryTestOverride:string;
{$ENDIF}
implementation
uses LCLIntf, Dialogs, {$IFDEF LINUX}LinuxControlStyle,{$ENDIF}{$IF defined(DARWIN) or defined(LINUX)}LetsAssistNativeProxy,{$ENDIF} LetsAssistNostrRelays,LetsAssistProxyCredentials, LetsAssistCrypto, ComCtrls, LetsAssistSettingsStore, GuiPageScrollBar, GuiMemoAutoScroll,
  {$IFDEF WINDOWS}WindowsPACResolver,{$ENDIF} LetsAssistLogPaths, LetsAssistProxy, LetsAssistRendezvousIdentity;
procedure TSystemProxyDetection.Execute;
begin
 {$IFDEF LETSASSIST_TEST_ACCESS}
 if SystemProxyDetectionTestEnabled then begin ProxyURL:=SystemProxyDetectionTestURL;Exit;end;
 {$ENDIF}
 try
 {$IFDEF WINDOWS}ProxyURL:=DetectSystemProxy('https://nostr.mom');{$ELSE}{$IF defined(DARWIN) or defined(LINUX)}ProxyURL:=DetectNativeSystemProxy('https://nostr.mom');{$ELSE}{$FATAL Unsupported system proxy platform}{$ENDIF}{$ENDIF}
 except on E:Exception do Failure:=E.Message;end;
end;
function NetBirdSettingsPath: string;
begin
  {$IFDEF LETSASSIST_TEST_ACCESS}
  if SettingsDirectoryTestOverride<>'' then Exit(IncludeTrailingPathDelimiter(SettingsDirectoryTestOverride)+'netbird-v1.txt');
  {$ENDIF}
  {$IFDEF WINDOWS}
  Result := IncludeTrailingPathDelimiter(
    GetEnvironmentVariable('LOCALAPPDATA')) + 'LetsAssist' +
    DirectorySeparator + 'netbird-v1.txt';
  {$ELSE}
  Result:=LetsAssistDataDirectory+'netbird-v1.txt';
  {$ENDIF}
end;

function ListeningPortSettingsPath: string;
begin
  Result := ExtractFilePath(NetBirdSettingsPath) + 'listening-port.txt';
end;


constructor TLetsAssistSettingsPanel.CreateBound(AOwner: TComponent; AView: TPanel);
var ProxySettings: TProxySettings; Kind:TProxyType;
  function Component(const AName: string): TComponent;
  begin
    Result := AOwner.FindComponent(AName);
    if not Assigned(Result) then raise Exception.Create('Missing GUI control: ' + AName);
  end;
begin
  inherited Create(AOwner);
  FView := AView;
  (Component('ProjectRelaysMemo') as TMemo).Text:=PROJECT_NOSTR_RELAYS;
  FCustomRelays:=Component('CustomRelaysMemo') as TMemo;
  TNativeMemoAutoScroll.CreateBound(Self,FCustomRelays);
  FRelayStatus:=Component('RelayStatus') as TLabel;
  try FCustomRelays.Text:=LoadNostrRelays(ExtractFilePath(NetBirdSettingsPath)+'nostr-relays-v1.txt',False);
  except on E:Exception do FRelayStatus.Caption:='Could not load relays: '+E.Message;end;
  (Component('SaveRelaysButton') as TButton).OnClick:=@SaveRelaysClicked;
  TPageScrollBar.CreateBound(Self,Component('RelaysScroll') as TScrollBox,Component('RelaysScrollTrack') as TPaintBox);
  FDiagnosticsButton := Component('OpenLogButton') as TButton;
  FSavePortButton := Component('SavePortButton') as TButton;
  FSaveButton := Component('SaveNetworkButton') as TButton;
  FVerifyButton := Component('VerifyButton') as TButton;
  FDiagnosticsPage := Component('DiagnosticsScroll') as TScrollBox;
  FGeneralPage := Component('GeneralScroll') as TScrollBox;
  FNetworkPage := Component('NetworkScroll') as TScrollBox;
  TPageScrollBar.CreateBound(Self, Component('ProxyScroll') as TScrollBox, Component('ProxyScrollTrack') as TPaintBox);
  FProxyDirect := Component('ProxyDirect') as TRadioButton;
  FProxySystem := Component('ProxySystem') as TRadioButton;
  FProxyManual := Component('ProxyManual') as TRadioButton;
  FProxyHost := Component('ProxyHost') as TEdit;
  FProxyPort := Component('ProxyPort') as TEdit;
  FProxyStatus := Component('ProxyStatus') as TLabel;
  FProxyUser:=Component('ProxyUser') as TEdit;
  FProxyPassword:=Component('ProxyPassword') as TEdit;
  FProxyType:=Component('ProxyType') as TComboBox;
  FProxyVerifyCertificate:=Component('ProxyVerifyCertificate') as TCheckBox;
  with Component('ProxyVerifyCertificateLabel') as TLabel do begin
    OnClick:=@CheckCaptionClicked; Tag:=PtrInt(FProxyVerifyCertificate);
  end;
  FProxyDirect.Checked := True;
  ProxySettings:=Default(TProxySettings);ProxySettings.ProxyType:=ptHttps;
  try
    ProxySettings := LoadProxySettings(ExtractFilePath(NetBirdSettingsPath) + 'proxy-v1.txt');
    FProxyHost.Text := ProxySettings.Host; FProxyPort.Text := ProxySettings.Port;
    FProxyDirect.Checked := ProxySettings.Mode = pmDirect;
    FProxySystem.Checked := ProxySettings.Mode = pmSystem;
    FProxyManual.Checked := ProxySettings.Mode = pmManual;
    FProxyUser.Text:=ProxySettings.UserName;
    FProxyVerifyCertificate.Checked:=not ProxySettings.SkipTLSVerify;
    case ProxySettings.ProxyType of
      ptHttp: FProxyType.ItemIndex:=0;
      ptHttps: FProxyType.ItemIndex:=1;
      ptSocks5: FProxyType.ItemIndex:=2;
    end;
    { The constructor reads metadata only. Secrets belong to the selected page. }
    if not SettingsExist(ExtractFilePath(NetBirdSettingsPath) + 'proxy-v1.txt') and
      (GetEnvironmentVariable('LETSASSIST_HTTP_PROXY') <> '') then
      FProxyStatus.Caption := 'A launcher is configuring the proxy for this run. Save your preference here to replace it immediately.';
  except on E: Exception do FProxyStatus.Caption := 'Could not load proxy settings: ' + E.Message; end;
  FProxyDraft:=ProxySettings;
  FProxyDraft.Password:=FProxyPassword.Text;
  FShownProxyType:=FProxyDraft.ProxyType;
  for Kind:=Low(TProxyType) to High(TProxyType) do begin
    FManualDrafts[Kind]:=LoadManualProxySettings(ExtractFilePath(NetBirdSettingsPath)+'proxy-v1.txt',Kind);
  end;

  FShownSystem:=FProxySystem.Checked;
  FShownDirect:=FProxyDirect.Checked;
  FDetectionTimer:=TTimer.Create(Self);FDetectionTimer.Enabled:=False;
  FDetectionTimer.Interval:=200;FDetectionTimer.OnTimer:=@DetectionTick;
  FProxyDirect.OnChange := @ProxyChanged;
  FProxySystem.OnChange := @ProxyChanged;
  FProxyManual.OnChange := @ProxyChanged;
  FProxyType.OnChange := @ProxyChanged;
  (Component('ProxyDirectLabel') as TLabel).OnClick := @ProxyLabelClicked;
  (Component('ProxySystemLabel') as TLabel).OnClick := @ProxyLabelClicked;
  (Component('ProxyManualLabel') as TLabel).OnClick := @ProxyLabelClicked;
  FProxyDirect.AccessibleName := 'Direct connection';
  FProxySystem.AccessibleName := 'Use system proxy';
  FProxyManual.AccessibleName := 'Manual proxy';
  (Component('SaveProxyButton') as TButton).OnClick := @SaveProxyClicked;
  DisplayProxy;ProxyChanged(nil);

  TPageScrollBar.CreateBound(Self, FGeneralPage, Component('GeneralScrollTrack') as TPaintBox);
  TPageScrollBar.CreateBound(Self, FNetworkPage, Component('NetworkScrollTrack') as TPaintBox);
  TPageScrollBar.CreateBound(Self, FDiagnosticsPage, Component('DiagnosticsScrollTrack') as TPaintBox);
  FListeningPortEdit := Component('ListeningPortEdit') as TEdit;
  FManagementEdit := Component('ManagementEdit') as TEdit;
  FCredentialEdit := Component('CredentialEdit') as TEdit;
  FNetBirdCredentialLink := Component('NetBirdCredentialLink') as TLabel;
  FNetBirdCredentialLink.OnClick := @OpenNetBirdCredential;
  FPortStatus := Component('PortStatus') as TLabel;
  FStatusLabel := Component('NetworkStatus') as TLabel;
  FMethodDescription := Component('MethodDescription') as TLabel;
  FFooter := Component('NetworkFooter') as TPanel;
  FMenu := Component('SettingsMenu') as TListBox;
  {$IFDEF DARWIN}
  FMenu.Items.Add(StrPermissionsTitle);
  TPageScrollBar.CreateBound(Self,Component('PermissionsScroll') as TScrollBox,
    Component('PermissionsScrollTrack') as TPaintBox);
  {$ELSE}
  (Component('PermissionsTab') as TPage).Visible:=False;
  {$ENDIF}
  FMethodToken := Component('MethodToken') as TRadioButton;
  FMethodSetupKey := Component('MethodSetupKey') as TRadioButton;
  FMethodToken.AccessibleName := 'Personal Access Token';
  FMethodSetupKey.AccessibleName := 'Setup key';
  (Component('MethodTokenLabel') as TLabel).OnClick := @MethodLabelClicked;
  (Component('MethodSetupKeyLabel') as TLabel).OnClick := @MethodLabelClicked;
  FSettings := TWindowsNetBirdSettings.Create(NetBirdSettingsPath);
  FDiagnosticsButton.OnClick := @DiagnosticsClicked;
  FSavePortButton.OnClick := @SavePortClicked;
  FSaveButton.OnClick := @SaveClicked;
  FVerifyButton.OnClick := @VerifyClicked;
  FMethodToken.OnChange := @MethodChanged;
  FMethodSetupKey.OnChange := @MethodChanged;
  FMenu.OnSelectionChange := @MenuChanged;
  FShownCredential := ncPersonalAccessToken;
  ShowCredential(ncPersonalAccessToken);
  try
    FListeningPortEdit.Text := IntToStr(LoadListeningPort(ListeningPortSettingsPath));
  except
    on E: Exception do FPortStatus.Caption := Format(StrPortReadError, [E.Message]);
  end;
  Visible := False;
end;

destructor TLetsAssistSettingsPanel.Destroy;
var Kind:TProxyType;
begin
  if Assigned(FDetectionTimer) then FDetectionTimer.Enabled:=False;
  if Assigned(FDetection) then begin FDetection.WaitFor;FreeAndNil(FDetection);end;
  { A form can destroy its visual children before its owned components.
    Unbind only while the owner is alive; never dereference dead controls. }
  if Assigned(Owner) and not (csDestroying in Owner.ComponentState) then
  begin
    (Owner.FindComponent('SaveRelaysButton') as TButton).OnClick:=nil;
    if Assigned(FMethodToken) then FMethodToken.OnChange := nil;
    if Assigned(FMethodSetupKey) then FMethodSetupKey.OnChange := nil;
    if Assigned(FNetBirdCredentialLink) then FNetBirdCredentialLink.OnClick := nil;
    (Owner.FindComponent('MethodTokenLabel') as TLabel).OnClick := nil;
    (Owner.FindComponent('MethodSetupKeyLabel') as TLabel).OnClick := nil;
    if Assigned(FMenu) then FMenu.OnSelectionChange := nil;
    if Assigned(FDiagnosticsButton) then FDiagnosticsButton.OnClick := nil;
    if Assigned(FSavePortButton) then FSavePortButton.OnClick := nil;
    if Assigned(FSaveButton) then FSaveButton.OnClick := nil;
    if Assigned(FVerifyButton) then FVerifyButton.OnClick := nil;
  end;
  SecureClearString(FTokenValue);SecureClearString(FSetupKeyValue);
  SecureClearString(FProxyDraft.Password);SecureClearString(FProxyDraft.SystemPassword);
  for Kind:=Low(TProxyType) to High(TProxyType) do begin
    SecureClearString(FManualDrafts[Kind].Password);SecureClearString(FManualDrafts[Kind].SystemPassword);
  end;
  FSettings.Free;
  inherited Destroy;
end;

function TLetsAssistSettingsPanel.GetVisible: Boolean;
begin Result := FView.Visible; end;
procedure TLetsAssistSettingsPanel.ProxyChanged(Sender: TObject);
var Kind:TProxyType;
begin
 if FUpdatingProxy then Exit;
 if (Sender=FProxyType) and not FShownDirect and not FShownSystem then begin
   Kind:=ptHttp;case FProxyType.ItemIndex of 1:Kind:=ptHttps;2:Kind:=ptSocks5;end;
   if Kind<>FShownProxyType then begin
    StashProxy;CopyManualProxy(FProxyDraft,FManualDrafts[Kind]);FShownProxyType:=Kind;DisplayProxy;
   end;
 end;
 // Radio controls may report the unchecked half of a selection transition.
 if not (FProxyDirect.Checked or FProxySystem.Checked or FProxyManual.Checked) then Exit;
 if (FShownSystem<>FProxySystem.Checked) or (FShownDirect<>FProxyDirect.Checked) then begin
   StashProxy;FShownSystem:=FProxySystem.Checked;FShownDirect:=FProxyDirect.Checked;DisplayProxy;
   if FShownSystem then DetectProxy;
 end;
 case FProxyType.ItemIndex of
  0: FProxyPort.TextHint:='80';
  1: FProxyPort.TextHint:='443';
  2: FProxyPort.TextHint:='1080';
 end;
 FProxyHost.Enabled:=not FProxyDirect.Checked; FProxyPort.Enabled:=FProxyHost.Enabled;
 FProxyHost.ReadOnly:=not FProxyManual.Checked;FProxyPort.ReadOnly:=not FProxyManual.Checked;
 FProxyType.Enabled:=FProxyManual.Checked;
 FProxyUser.Enabled:=FProxyManual.Checked or (FShownSystem and FSystemDetected and (FDetectedProxy<>''));
 FProxyPassword.Enabled:=FProxyUser.Enabled;
 FProxyVerifyCertificate.Enabled:=FProxyManual.Checked and (FProxyType.ItemIndex=1);
 (Owner.FindComponent('ProxyVerifyCertificateLabel') as TLabel).Enabled:=FProxyVerifyCertificate.Enabled;
end;
procedure TLetsAssistSettingsPanel.StashProxy;
begin
 if FShownDirect then Exit; // Empty Direct controls are presentation, not saved settings.
 if FShownSystem and SameText(FDetectedProxy,FProxyDraft.SystemCredentialProxy) and
    not FSystemCredentialsLoaded then Exit;
 if not FShownSystem and not FManualCredentialsLoaded[FShownProxyType] then Exit;
 if FShownSystem then begin
   if FSystemDetected and (FDetectedProxy<>'') then begin
     if not SameText(FDetectedProxy,FProxyDraft.SystemCredentialProxy) and
       (FProxyUser.Text='') and (FProxyPassword.Text='') then Exit;
     FSystemCredentialsLoaded:=True;
     FProxyDraft.SystemCredentialProxy:=FDetectedProxy;
     FProxyDraft.SystemUserName:=Trim(FProxyUser.Text);FProxyDraft.SystemPassword:=FProxyPassword.Text;
   end;
 end else begin
   FProxyDraft.Host:=Trim(FProxyHost.Text);FProxyDraft.Port:=Trim(FProxyPort.Text);
   FProxyDraft.ProxyType:=FShownProxyType;
   FProxyDraft.UserName:=Trim(FProxyUser.Text);FProxyDraft.Password:=FProxyPassword.Text;
   FProxyDraft.SkipTLSVerify:=not FProxyVerifyCertificate.Checked;
   FManualDrafts[FShownProxyType]:=FProxyDraft;
 end;
end;
procedure TLetsAssistSettingsPanel.DisplayProxy;
var Authority:string;P:Integer;
begin
 if FProxyPageActive then LoadShownProxyCredential;
 FUpdatingProxy:=True;
 try
 if FShownDirect then begin
   FProxyType.ItemIndex:=0;
   FProxyHost.Text:='';FProxyPort.Text:='';FProxyUser.Text:='';FProxyPassword.Text:='';
   FProxyVerifyCertificate.Checked:=True;
 end else if FShownSystem then begin
   FProxyType.ItemIndex:=0;FProxyHost.Text:='';FProxyPort.Text:='';FProxyUser.Text:='';FProxyPassword.Text:='';
   FProxyVerifyCertificate.Checked:=True;
   if FSystemDetected and (FDetectedProxy<>'') then begin
     Authority:=ProxyAuthority(FDetectedProxy);P:=LastDelimiter(':',Authority);
     FProxyHost.Text:=Copy(Authority,1,P-1);FProxyPort.Text:=Copy(Authority,P+1,MaxInt);
     if SameText(FDetectedProxy,FProxyDraft.SystemCredentialProxy) then begin
       FProxyUser.Text:=FProxyDraft.SystemUserName;FProxyPassword.Text:=FProxyDraft.SystemPassword;
     end;
   end;
 end else begin
   FProxyHost.Text:=FProxyDraft.Host;FProxyPort.Text:=FProxyDraft.Port;
   case FProxyDraft.ProxyType of ptHttp:FProxyType.ItemIndex:=0;ptHttps:FProxyType.ItemIndex:=1;ptSocks5:FProxyType.ItemIndex:=2;end;
   FProxyUser.Text:=FProxyDraft.UserName;FProxyPassword.Text:=FProxyDraft.Password;
   FProxyVerifyCertificate.Checked:=not FProxyDraft.SkipTLSVerify;
 end;
 finally FUpdatingProxy:=False;end;
end;
procedure TLetsAssistSettingsPanel.DetectProxy;
begin
 if Assigned(FDetection) then Exit;
 StashProxy;FSystemDetected:=False;FDetectedProxy:='';DisplayProxy;
 FProxyStatus.Caption:='Detecting system proxy for the rendezvous...';
 FDetection:=TSystemProxyDetection.Create(True);FDetection.FreeOnTerminate:=False;FDetection.Start;
 FDetectionTimer.Enabled:=True;ProxyChanged(nil);
end;
procedure TLetsAssistSettingsPanel.DetectionTick(Sender:TObject);
begin
 if not Assigned(FDetection) or not FDetection.Finished then Exit;
 FDetectionTimer.Enabled:=False;
 if FShownSystem then begin
   FSystemDetected:=FDetection.Failure='';FDetectedProxy:=FDetection.ProxyURL;
   if not FSystemDetected then FProxyStatus.Caption:='System proxy detection failed: '+FDetection.Failure
   else if FDetectedProxy='' then FProxyStatus.Caption:='Rendezvous: Direct connection. PAC may select a proxy for other destinations.'
   else FProxyStatus.Caption:='Proxy shown for the rendezvous. Credentials apply only to this proxy address and port.';
   DisplayProxy;ProxyChanged(nil);
 end;
 FreeAndNil(FDetection);
end;
procedure TLetsAssistSettingsPanel.ProxyLabelClicked(Sender: TObject);
begin ((Sender as TLabel).FocusControl as TRadioButton).Checked := True; end;
procedure TLetsAssistSettingsPanel.SaveProxyClicked(Sender: TObject);
var S: TProxySettings;
begin
  if (not FShownDirect) and ((FShownSystem and FSystemDetected and (FDetectedProxy<>'') and
      SameText(FDetectedProxy,FProxyDraft.SystemCredentialProxy) and not FSystemCredentialsLoaded) or
    ((not FShownSystem) and not FManualCredentialsLoaded[FShownProxyType])) then Exit;
  StashProxy;S:=FProxyDraft; S.Mode := pmDirect;
  if FProxySystem.Checked then S.Mode := pmSystem;
  if FProxyManual.Checked then S.Mode := pmManual;
  try
    if FShownSystem and Assigned(FDetection) then raise EConvertError.Create('Wait for system proxy detection to finish.');
    if Assigned(FOnProxySaving) then FOnProxySaving(Self);
    SaveProxySettings(ExtractFilePath(NetBirdSettingsPath) + 'proxy-v1.txt', S,
      not FManualCredentialsLoaded[FShownProxyType],not FSystemCredentialsLoaded);
    FProxyStatus.Caption := 'Proxy settings saved. Applying changes...';
    if Assigned(FOnProxySaved) then FOnProxySaved(Self);
  except on E: Exception do FProxyStatus.Caption := 'Proxy settings were not saved: ' + E.Message; end;
end;
procedure TLetsAssistSettingsPanel.SaveRelaysClicked(Sender:TObject);
var L:TStringList;
begin
 L:=TStringList.Create;
 try
  try
   L.Text:=NormalizeNostrRelays(FCustomRelays.Text);
   if Assigned(FOnRelaysSaving) then FOnRelaysSaving(Self);
   WriteSettings(ExtractFilePath(NetBirdSettingsPath)+'nostr-relays-v1.txt',L);
   FCustomRelays.Text:=L.Text;
   if Assigned(FOnRelaysSaved) then FOnRelaysSaved(Self);
   FRelayStatus.Caption:='Relay settings saved.';
  except on E:Exception do FRelayStatus.Caption:='Could not save relays: '+E.Message;end;
 finally L.Free;end;
end;
procedure TLetsAssistSettingsPanel.SetVisible(AValue: Boolean);
var Icon:TComponent;
begin
 FView.Visible := AValue;if not AValue then FProxyPageActive:=False;
 Icon:=Owner.FindComponent('SettingsButton');
 if Icon is TControl then begin
  if AValue then TControl(Icon).Hint:=StrMainPageButton
  else TControl(Icon).Hint:=StrSettingsButton;
  TControl(Icon).AccessibleName:=TControl(Icon).Hint;
  TControl(Icon).Invalidate;
 end;
end;
procedure TLetsAssistSettingsPanel.BringToFront;
begin FView.BringToFront; end;
procedure TLetsAssistSettingsPanel.MenuChanged(ASender: TObject; AUser: Boolean);
begin
  if FChangingPage or (FMenu.ItemIndex < 0) then Exit;
  (Owner.FindComponent('SettingsPages') as TNotebook).PageIndex := FMenu.ItemIndex;
  FFooter.Visible := FMenu.ItemIndex = 1;
  (Owner.FindComponent('ProxyFooter') as TPanel).Visible := FMenu.ItemIndex = 2;
  FitChoiceCombo(Owner.FindComponent('ComboMonitor') as TComboBox);
  FitChoiceCombo(FProxyType);
  {$IFDEF LINUX}StyleLinuxButtons(Owner);{$ENDIF}
  FProxyPageActive := FMenu.ItemIndex = Ord(spProxy);
  if FMenu.ItemIndex<>Ord(spNetwork) then FNetworkAttempted:=False;
  case TSettingsPage(FMenu.ItemIndex) of
    spNetwork: LoadNetworkPage;
    spProxy: begin DisplayProxy; if FShownSystem then DetectProxy; end;
  end;
end;

procedure TLetsAssistSettingsPanel.SavePortClicked(ASender: TObject);
var Port: Word;
begin
  if not TryParseListeningPort(FListeningPortEdit.Text, Port) then
  begin
    FPortStatus.Caption := StrPortInvalid;
    Exit;
  end;
  try
    SaveListeningPort(ListeningPortSettingsPath, Port);
    FListeningPortEdit.Text := IntToStr(Port);
    FPortStatus.Caption := StrPortSaved;
  except
    on E: Exception do FPortStatus.Caption := Format(StrPortSaveError, [E.Message]);
  end;
end;


procedure TLetsAssistSettingsPanel.DiagnosticsClicked(ASender: TObject);
begin
  if Assigned(FOnShowDiagnostics) then
    FOnShowDiagnostics(Self);
end;


procedure TLetsAssistSettingsPanel.StashShownCredential;
begin
  case FShownCredential of
    ncPersonalAccessToken:
      FTokenValue := FCredentialEdit.Text;
  else
    FSetupKeyValue := FCredentialEdit.Text;
  end;
end;


procedure TLetsAssistSettingsPanel.ShowCredential(AValue: TNetBirdCredential);
begin
  FUpdatingMethod := True;
  try
    FMethodToken.Checked := AValue = ncPersonalAccessToken;
    FMethodSetupKey.Checked := AValue = ncSetupKey;
  finally FUpdatingMethod := False; end;
  FShownCredential := AValue;
  FVerifyButton.Enabled := AValue = ncPersonalAccessToken;
  case AValue of
    ncPersonalAccessToken:
      begin
        FMethodDescription.Caption :=
          StrTokenDescription + ' ' + StrNetBirdTokenPath;
        FNetBirdCredentialLink.Caption := StrOpenNetBirdForToken;
        FCredentialEdit.Text := FTokenValue;
      end;
  else
    FMethodDescription.Caption :=
      StrSetupKeyDescription;
    FNetBirdCredentialLink.Caption := StrOpenNetBirdSetupKeys;
    FCredentialEdit.Text := FSetupKeyValue;
  end;
end;

procedure TLetsAssistSettingsPanel.OpenNetBirdCredential(Sender: TObject);
var URL: string;
begin
  if FShownCredential = ncSetupKey then
    URL := 'https://app.netbird.io/settings?tab=setup-keys'
  else
    URL := 'https://app.netbird.io/team/service-users';
  if not LCLIntf.OpenURL(URL) then
    MessageDlg(Format(StrCannotOpenNetBirdDashboard, [URL]), mtError, [mbOK], 0);
end;

{ Switching keeps what was typed for the other one. It is put back into its
  slot before the field is given over, so choosing the token for a moment and
  coming back finds the setup key exactly as it was left. }

procedure TLetsAssistSettingsPanel.MethodChanged(ASender: TObject);
begin
  if FUpdatingMethod or not (ASender is TRadioButton) or not TRadioButton(ASender).Checked then Exit;
  StashShownCredential;
  if FMethodToken.Checked then
    ShowCredential(ncPersonalAccessToken)
  else
    ShowCredential(ncSetupKey);
end;

procedure TLetsAssistSettingsPanel.MethodLabelClicked(ASender: TObject);
var Choice: TRadioButton;
begin
  Choice := (ASender as TLabel).FocusControl as TRadioButton;
  Choice.Checked := True;
  if Choice.CanFocus then Choice.SetFocus;
end;


function TLetsAssistSettingsPanel.CurrentSettings: TNetBirdSettings;
begin
  LoadNetworkPage;
  if not FNetworkLoaded then raise Exception.Create(StrCredentialsUnreadable);
  StashShownCredential;
  Result := Default(TNetBirdSettings);
  Result.PersonalAccessToken := Trim(FTokenValue);
  Result.SetupKey := Trim(FSetupKeyValue);
  Result.ManagementUrl := Trim(FManagementEdit.Text);
  Result.Preferred := FShownCredential;
end;


procedure TLetsAssistSettingsPanel.ReportStatus(const AText: string);
begin
  FStatusLabel.Caption := AText;
end;


procedure TLetsAssistSettingsPanel.CheckCaptionClicked(ASender: TObject);
var
  Box: TCheckBox;
begin
  if not (ASender is TLabel) then
    Exit;
  Box := TCheckBox(TLabel(ASender).Tag);
  if Assigned(Box) then
    Box.Checked := not Box.Checked;
end;


procedure TLetsAssistSettingsPanel.VerifyClicked(ASender: TObject);
begin
  if Assigned(FOnVerifyToken) then
    FOnVerifyToken(Self)
  else
    ReportStatus(StrCheckNotAvailable);
end;


procedure TLetsAssistSettingsPanel.SaveClicked(ASender: TObject);
var
  Values: TNetBirdSettings;
begin
  try
    Values := CurrentSettings;
    FSettings.Save(Values);
    if not TWindowsNetBirdSettings.IsUsable(Values) then
      ReportStatus(StrSavedNoCredential)
    else if Values.Preferred = ncPersonalAccessToken then
      ReportStatus(StrSavedWillUseToken)
    else
      ReportStatus(StrSavedWillUseSetupKey);
  except
    on E: Exception do
      ReportStatus(Format(StrNotSaved, [E.Message]));
  end;
end;


procedure TLetsAssistSettingsPanel.LoadNetworkPage;
var Readable:Boolean; Stored:TNetBirdSettings;
begin
  if FNetworkLoaded or FNetworkAttempted then Exit;
  FNetworkAttempted:=True;
  try
    Readable := FSettings.Load(Stored);
    if Readable then begin
      FTokenValue := Stored.PersonalAccessToken;
      FSetupKeyValue := Stored.SetupKey;
      FManagementEdit.Text := Stored.ManagementUrl;
      ShowCredential(Stored.Preferred);
    end;
    FNetworkLoaded:=True;
    if (not Readable) and SettingsExist(NetBirdSettingsPath) then
      ReportStatus(StrCredentialsUnreadable)
    else ReportStatus('');
  except
    on E:Exception do ReportStatus(StrCredentialsUnreadable);
  end;
  FSaveButton.Enabled:=FNetworkLoaded;
  FVerifyButton.Enabled:=FNetworkLoaded;
end;

procedure TLetsAssistSettingsPanel.LoadShownProxyCredential;
var Ready:Boolean;
begin
  Ready:=False;
  try
    if FShownDirect then Ready:=True
    else if FShownSystem then begin
      { The stored credential is usable only for the proxy selected by PAC. }
      if not FSystemDetected or (FDetectedProxy='') or
        not SameText(FDetectedProxy,FProxyDraft.SystemCredentialProxy) then begin
        Ready:=True;
      end
      else begin
        if not FSystemCredentialsLoaded then begin
          FProxyDraft.SystemPassword:=UnprotectProxyPassword(FProxyDraft.SystemPasswordProtected);
          FSystemCredentialsLoaded:=True;
        end;
        Ready:=True;
      end;
    end else begin
      if not FManualCredentialsLoaded[FShownProxyType] then begin
        FProxyDraft.Password:=UnprotectProxyPassword(FProxyDraft.PasswordProtected);
        FManualDrafts[FShownProxyType].Password:=FProxyDraft.Password;
        FManualCredentialsLoaded[FShownProxyType]:=True;
      end;
      Ready:=True;
    end;
  except on E:Exception do FProxyStatus.Caption:='Could not load proxy settings: '+E.Message;end;
  (Owner.FindComponent('SaveProxyButton') as TButton).Enabled:=Ready;
end;

procedure TLetsAssistSettingsPanel.ShowPage(APage: TSettingsPage);
begin
  FChangingPage:=True;
  try FMenu.ItemIndex := Ord(APage);finally FChangingPage:=False;end;
  MenuChanged(nil,False);
  Visible := True;
  BringToFront;
end;

end.
