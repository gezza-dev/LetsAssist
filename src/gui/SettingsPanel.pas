unit SettingsPanel;
{$mode objfpc}{$H+}
interface
uses Classes, Controls, ExtCtrls, Forms, Graphics, StdCtrls, SysUtils,
  LetsAssistStrings, LetsAssistListeningPort, WindowsNetBirdSettings, GuiLayout;
type
  TSettingsPage = (spGeneral, spNetwork, spDiagnostics);
  TLetsAssistSettingsPanel = class(TComponent)
  private
    FView: TPanel;
    FDiagnosticsButton, FSavePortButton, FSaveButton, FVerifyButton: TButton;
    FDiagnosticsPage, FGeneralPage, FNetworkPage: TScrollBox;
    FListeningPortEdit, FManagementEdit, FCredentialEdit: TEdit;
    FPortStatus, FStatusLabel, FMethodDescription: TLabel;
    FFooter: TPanel;
    FMenu: TListBox;
    FMethodToken, FMethodSetupKey: TRadioButton;
    FUpdatingMethod: Boolean;
    FSettings: TWindowsNetBirdSettings;
    FOnShowDiagnostics, FOnVerifyToken: TNotifyEvent;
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
    property OnShowDiagnostics: TNotifyEvent read FOnShowDiagnostics write FOnShowDiagnostics;
    property OnVerifyToken: TNotifyEvent read FOnVerifyToken write FOnVerifyToken;
  end;
function NetBirdSettingsPath: string;
function ListeningPortSettingsPath: string;
implementation
uses ComCtrls, LetsAssistSettingsStore, GuiPageScrollBar;
function NetBirdSettingsPath: string;
begin
  Result := IncludeTrailingPathDelimiter(
    GetEnvironmentVariable('LOCALAPPDATA')) + 'LetsAssist' +
    DirectorySeparator + 'netbird-v1.txt';
end;

function ListeningPortSettingsPath: string;
begin
  Result := ExtractFilePath(NetBirdSettingsPath) + 'listening-port.txt';
end;


constructor TLetsAssistSettingsPanel.CreateBound(AOwner: TComponent; AView: TPanel);
  function Component(const AName: string): TComponent;
  begin
    Result := AOwner.FindComponent(AName);
    if not Assigned(Result) then raise Exception.Create('Missing GUI control: ' + AName);
  end;
begin
  inherited Create(AOwner);
  FView := AView;
  FDiagnosticsButton := Component('OpenLogButton') as TButton;
  FSavePortButton := Component('SavePortButton') as TButton;
  FSaveButton := Component('SaveNetworkButton') as TButton;
  FVerifyButton := Component('VerifyButton') as TButton;
  FDiagnosticsPage := Component('DiagnosticsScroll') as TScrollBox;
  FGeneralPage := Component('GeneralScroll') as TScrollBox;
  FNetworkPage := Component('NetworkScroll') as TScrollBox;
  TPageScrollBar.CreateBound(Self, FGeneralPage, Component('GeneralScrollTrack') as TPaintBox);
  TPageScrollBar.CreateBound(Self, FNetworkPage, Component('NetworkScrollTrack') as TPaintBox);
  TPageScrollBar.CreateBound(Self, FDiagnosticsPage, Component('DiagnosticsScrollTrack') as TPaintBox);
  FListeningPortEdit := Component('ListeningPortEdit') as TEdit;
  FManagementEdit := Component('ManagementEdit') as TEdit;
  FCredentialEdit := Component('CredentialEdit') as TEdit;
  FPortStatus := Component('PortStatus') as TLabel;
  FStatusLabel := Component('NetworkStatus') as TLabel;
  FMethodDescription := Component('MethodDescription') as TLabel;
  FFooter := Component('NetworkFooter') as TPanel;
  FMenu := Component('SettingsMenu') as TListBox;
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
  with Component('AutoAcceptLabel') as TLabel do
  begin
    OnClick := @CheckCaptionClicked;
    Tag := PtrInt(Component('CheckAutoAcceptConsent'));
  end;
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
begin
  { A form can destroy its visual children before its owned components.
    Unbind only while the owner is alive; never dereference dead controls. }
  if Assigned(Owner) and not (csDestroying in Owner.ComponentState) then
  begin
    if Assigned(FMethodToken) then FMethodToken.OnChange := nil;
    if Assigned(FMethodSetupKey) then FMethodSetupKey.OnChange := nil;
    (Owner.FindComponent('MethodTokenLabel') as TLabel).OnClick := nil;
    (Owner.FindComponent('MethodSetupKeyLabel') as TLabel).OnClick := nil;
    if Assigned(FMenu) then FMenu.OnSelectionChange := nil;
    if Assigned(FDiagnosticsButton) then FDiagnosticsButton.OnClick := nil;
    if Assigned(FSavePortButton) then FSavePortButton.OnClick := nil;
    if Assigned(FSaveButton) then FSaveButton.OnClick := nil;
    if Assigned(FVerifyButton) then FVerifyButton.OnClick := nil;
    if Assigned(Owner.FindComponent('AutoAcceptLabel')) then
      (Owner.FindComponent('AutoAcceptLabel') as TLabel).OnClick := nil;
  end;
  FSettings.Free;
  inherited Destroy;
end;

function TLetsAssistSettingsPanel.GetVisible: Boolean;
begin Result := FView.Visible; end;
procedure TLetsAssistSettingsPanel.SetVisible(AValue: Boolean);
begin FView.Visible := AValue; end;
procedure TLetsAssistSettingsPanel.BringToFront;
begin FView.BringToFront; end;
procedure TLetsAssistSettingsPanel.MenuChanged(ASender: TObject; AUser: Boolean);
begin
  if FMenu.ItemIndex < 0 then Exit;
  (Owner.FindComponent('SettingsPages') as TNotebook).PageIndex := FMenu.ItemIndex;
  FFooter.Visible := FMenu.ItemIndex = 1;
  FitChoiceCombo(Owner.FindComponent('ComboMonitor') as TComboBox);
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
          StrTokenDescription;
        FCredentialEdit.Text := FTokenValue;
      end;
  else
    FMethodDescription.Caption :=
      StrSetupKeyDescription;
    FCredentialEdit.Text := FSetupKeyValue;
  end;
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
  Values := CurrentSettings;
  try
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


procedure TLetsAssistSettingsPanel.ShowPage(APage: TSettingsPage);
var
  Readable: Boolean;
  Stored: TNetBirdSettings;
begin
  Readable := FSettings.Load(Stored);
  if Readable then
  begin
    FTokenValue := Stored.PersonalAccessToken;
    FSetupKeyValue := Stored.SetupKey;
    FManagementEdit.Text := Stored.ManagementUrl;
    ShowCredential(Stored.Preferred);
  end;
  FMenu.ItemIndex := Ord(APage);
  MenuChanged(nil, False);
  { An empty field says nothing was ever saved. Something was saved and cannot
    be read back is a different thing, and the technician is the only one who
    can do anything about it. Saying so is what was missing when a credential
    was stored, confirmed, and quietly gone by the next start. }
  if (not Readable) and SettingsExist(NetBirdSettingsPath) then
    ReportStatus(StrCredentialsUnreadable)
  else
    ReportStatus('');
  Visible := True;
  BringToFront;
end;

end.
