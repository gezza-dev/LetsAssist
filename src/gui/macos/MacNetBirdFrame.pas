unit MacNetBirdFrame;
{$mode objfpc}{$H+}
interface
uses MacTokenCheck,Classes,SysUtils,Forms,Controls,StdCtrls,ExtCtrls,MacNetBirdSettings,
  LetsAssistHttpIntf,LetsAssistRendezvousIntf,LetsAssistNetBirdApi;
type
  TMacNetBirdFrame=class(TFrame)
    IntroLabel,ProviderLabel,ServerLabel,CredentialLabel,SecretLabel,ResultLabel:TLabel;
    ProviderCombo,CredentialCombo:TComboBox;
    ServerEdit,SecretEdit:TEdit;
    CheckButton,SaveButton,RemoveButton,CancelButton:TButton;
    CheckTimer:TTimer;
    procedure DiscardButtonClick(Sender:TObject);
    procedure ChoiceChanged(Sender:TObject);
    procedure SaveButtonClick(Sender:TObject);
    procedure RemoveButtonClick(Sender:TObject);
    procedure CheckButtonClick(Sender:TObject);
    procedure CheckTimerTimer(Sender:TObject);
  private
    FStore:TMacNetBirdSettings;
    FCheck:TMacTokenCheck;
    FRuntime:string;
    FReadable,FLoaded,FLocked:Boolean;
    function Config:TMacNetBirdConfig;
    procedure UpdateControls;
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure OpenEditor;
    procedure CloseEditor;
    procedure SetSessionLocked(Value:Boolean);
  end;
implementation
uses MacHttpTransport;
{$R *.lfm}
constructor TMacNetBirdFrame.Create(AOwner:TComponent);
begin
  inherited Create(AOwner);
  UpdateControls;
end;
procedure TMacNetBirdFrame.OpenEditor;
var Saved:TMacNetBirdConfig;
begin
  if FLoaded or FLocked then Exit;
  FLoaded:=True;FReadable:=False;
  ResultLabel.Caption:='Choose the service and enter the credential here.';
  ProviderCombo.ItemIndex:=0;CredentialCombo.ItemIndex:=0;
  FRuntime:=ExpandFileName(ExtractFilePath(ParamStr(0))+'../Frameworks/');
  Saved:=Default(TMacNetBirdConfig);
  try
    FStore:=TMacNetBirdSettings.Create(FRuntime+'libletsassist_settings.dylib');
    if FStore.Load(Saved) then begin
      if Saved.ManagementURL<>'' then ProviderCombo.ItemIndex:=1;
      ServerEdit.Text:=Saved.ManagementURL;CredentialCombo.ItemIndex:=Ord(Saved.Kind);SecretEdit.Text:=Saved.Secret;
      ResultLabel.Caption:='Configuration loaded from Keychain.';
    end;
    FReadable:=True;
  except on E:Exception do ResultLabel.Caption:=E.Message;end;
  ClearMacSecret(Saved.Secret);UpdateControls;
end;
procedure TMacNetBirdFrame.CloseEditor;
begin
  CheckTimer.Enabled:=False;FreeAndNil(FCheck);
  SecretEdit.Clear;ServerEdit.Clear;FreeAndNil(FStore);
  FReadable:=False;FLoaded:=False;UpdateControls;
end;
destructor TMacNetBirdFrame.Destroy;
begin CloseEditor;inherited Destroy;end;
procedure TMacNetBirdFrame.SetSessionLocked(Value:Boolean);
begin
  if FLocked=Value then Exit;
  FLocked:=Value;
  if Value then begin
    CloseEditor;
    ResultLabel.Caption:='NetBird settings are locked during an Internet connection. Disconnect to edit.';
  end else if IsVisible then OpenEditor;
  UpdateControls;
end;
procedure TMacNetBirdFrame.DiscardButtonClick(Sender:TObject);
begin
  if FLocked then Exit;
  CloseEditor;OpenEditor;
end;
function TMacNetBirdFrame.Config:TMacNetBirdConfig;
begin
  Result:=Default(TMacNetBirdConfig);
  if ProviderCombo.ItemIndex=1 then begin
    Result.ManagementURL:=Trim(ServerEdit.Text);
    if Result.ManagementURL='' then raise Exception.Create('Enter your NetBird server URL.');
  end;
  Result.Kind:=TMacNetBirdCredential(CredentialCombo.ItemIndex);Result.Secret:=Trim(SecretEdit.Text);
  ValidateMacNetBirdConfig(Result);
end;
procedure TMacNetBirdFrame.UpdateControls;
var Idle:Boolean;
begin
  Idle:=FReadable and not FLocked and not Assigned(FCheck);
  CancelButton.Enabled:=FLoaded and not FLocked;
  ProviderCombo.Enabled:=Idle;CredentialCombo.Enabled:=Idle;SecretEdit.Enabled:=Idle;
  ServerEdit.Enabled:=Idle and (ProviderCombo.ItemIndex=1);
  SaveButton.Enabled:=Idle;RemoveButton.Enabled:=Idle;
  CheckButton.Enabled:=Idle and (CredentialCombo.ItemIndex=0);
  if CredentialCombo.ItemIndex=0 then SecretLabel.Caption:='Personal access token'
  else SecretLabel.Caption:='Setup key';
end;
procedure TMacNetBirdFrame.ChoiceChanged(Sender:TObject);
begin UpdateControls;end;
procedure TMacNetBirdFrame.SaveButtonClick(Sender:TObject);
var Value:TMacNetBirdConfig;
begin
  Value:=Default(TMacNetBirdConfig);
  try
    try
      if not SaveButton.Enabled then Exit;
      Value:=Config;FStore.Save(Value);
      ResultLabel.Caption:='Configuration saved in Keychain.';
    except on E:Exception do ResultLabel.Caption:=E.Message;end;
  finally ClearMacSecret(Value.Secret);end;
end;
procedure TMacNetBirdFrame.RemoveButtonClick(Sender:TObject);
begin
  if not RemoveButton.Enabled then Exit;
  try FStore.Delete;SecretEdit.Clear;ResultLabel.Caption:='Saved NetBird configuration removed.';
  except on E:Exception do ResultLabel.Caption:=E.Message;end;
end;
procedure TMacNetBirdFrame.CheckButtonClick(Sender:TObject);
var Value:TMacNetBirdConfig;
begin
  Value:=Default(TMacNetBirdConfig);
  try
    try
      if not CheckButton.Enabled then Exit;
      Value:=Config;FCheck:=TMacTokenCheck.Create(FRuntime+'libletsassist_http.dylib',Value);
      ResultLabel.Caption:='Checking token with the selected NetBird server...';
      CheckTimer.Enabled:=True;UpdateControls;
    except on E:Exception do ResultLabel.Caption:=E.Message;end;
  finally ClearMacSecret(Value.Secret);end;
end;
procedure TMacNetBirdFrame.CheckTimerTimer(Sender:TObject);
begin
  if not Assigned(FCheck) or not FCheck.Finished then Exit;
  CheckTimer.Enabled:=False;FCheck.WaitFor;
  if FCheck.Success then ResultLabel.Caption:='Token accepted. Session creation permissions will be checked when connecting.'
  else ResultLabel.Caption:='Token verification failed. Check the credential, server and network.';
  FreeAndNil(FCheck);UpdateControls;
end;
end.
