unit SettingsForm;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  Controls,
  ExtCtrls,
  Forms,
  Graphics,
  StdCtrls,
  SysUtils,
  WindowsNetBirdSettings;

{ The settings, as pages behind the gear.

  Built in code for the same reason the main window is: what matters about it
  is a small set of deliberate sizes, and a form designer lets those drift
  back to the default on the next edit.

  Two pages so far. The network page is where a technician puts their own
  NetBird credentials; diagnostics is where the bench controls went when the
  main window was cleared, and most of what is on it will eventually go. }

type
  TSettingsPage = (spNetwork, spDiagnostics);

  TLetsAssistSettingsForm = class(TForm)
  private
    FDiagnosticsButton: TButton;
    FManagementEdit: TEdit;
    FMenu: TListBox;
    FNetworkPanel: TPanel;
    FDiagnosticsPanel: TPanel;
    FOnShowDiagnostics: TNotifyEvent;
    FOnVerifyToken: TNotifyEvent;
    FSettings: TWindowsNetBirdSettings;
    FSetupKeyEdit: TEdit;
    FStatusLabel: TLabel;
    FTokenEdit: TEdit;
    procedure BuildNetworkPage;
    procedure BuildDiagnosticsPage;
    procedure DiagnosticsClicked(ASender: TObject);
    procedure MenuChanged(ASender: TObject; AUser: Boolean);
    procedure SaveClicked(ASender: TObject);
    procedure VerifyClicked(ASender: TObject);
    function AddLabel(AParent: TWinControl; const AText: string;
      ATop: Integer; ABold: Boolean = False): TLabel;
    function AddSecretEdit(AParent: TWinControl; ATop: Integer): TEdit;
  public
    constructor CreateNew(AOwner: TComponent; ADummy: Integer = 0); override;
    destructor Destroy; override;
    { Loads what is stored and shows the window. }
    procedure ShowPage(APage: TSettingsPage);
    { What the network page currently holds, whether or not it was saved. }
    function CurrentSettings: TNetBirdSettings;
    procedure ReportStatus(const AText: string);
    property OnShowDiagnostics: TNotifyEvent read FOnShowDiagnostics
      write FOnShowDiagnostics;
    { Raised when the technician asks whether the token works. Checking it
      means talking to NetBird, which is not this window's business. }
    property OnVerifyToken: TNotifyEvent read FOnVerifyToken
      write FOnVerifyToken;
  end;

{ Where the settings live, beside the device identity. }
function NetBirdSettingsPath: string;

implementation

const
  SHELL_WIDTH = 660;
  SHELL_HEIGHT = 430;
  MENU_WIDTH = 170;
  SIDE_MARGIN = 20;
  FIELD_HEIGHT = 32;

function NetBirdSettingsPath: string;
begin
  Result := IncludeTrailingPathDelimiter(GetEnvironmentVariable('LOCALAPPDATA'))
    + 'LetsAssist' + DirectorySeparator + 'netbird-v1.txt';
end;

constructor TLetsAssistSettingsForm.CreateNew(AOwner: TComponent;
  ADummy: Integer);
begin
  inherited CreateNew(AOwner, ADummy);
  Caption := 'Impostazioni';
  BorderStyle := bsSizeable;
  Position := poMainFormCenter;
  ClientWidth := SHELL_WIDTH;
  ClientHeight := SHELL_HEIGHT;

  FSettings := TWindowsNetBirdSettings.Create(NetBirdSettingsPath);

  FMenu := TListBox.Create(Self);
  FMenu.Parent := Self;
  FMenu.Align := alLeft;
  FMenu.Width := MENU_WIDTH;
  FMenu.Items.Add('Rete');
  FMenu.Items.Add('Diagnostica');
  FMenu.OnSelectionChange := @MenuChanged;

  FNetworkPanel := TPanel.Create(Self);
  FNetworkPanel.Parent := Self;
  FNetworkPanel.Align := alClient;
  FNetworkPanel.BevelOuter := bvNone;

  FDiagnosticsPanel := TPanel.Create(Self);
  FDiagnosticsPanel.Parent := Self;
  FDiagnosticsPanel.Align := alClient;
  FDiagnosticsPanel.BevelOuter := bvNone;
  FDiagnosticsPanel.Visible := False;

  BuildNetworkPage;
  BuildDiagnosticsPage;
  FMenu.ItemIndex := 0;
end;

destructor TLetsAssistSettingsForm.Destroy;
begin
  FSettings.Free;
  inherited Destroy;
end;

function TLetsAssistSettingsForm.AddLabel(AParent: TWinControl;
  const AText: string; ATop: Integer; ABold: Boolean): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := AParent;
  Result.Left := SIDE_MARGIN;
  Result.Top := ATop;
  Result.Width := SHELL_WIDTH - MENU_WIDTH - SIDE_MARGIN * 2;
  Result.Caption := AText;
  Result.WordWrap := True;
  Result.Anchors := [akLeft, akTop, akRight];
  if ABold then
    Result.Font.Style := [fsBold];
end;

function TLetsAssistSettingsForm.AddSecretEdit(AParent: TWinControl;
  ATop: Integer): TEdit;
begin
  Result := TEdit.Create(Self);
  Result.Parent := AParent;
  Result.Left := SIDE_MARGIN;
  Result.Top := ATop;
  Result.Width := SHELL_WIDTH - MENU_WIDTH - SIDE_MARGIN * 2;
  Result.Height := FIELD_HEIGHT;
  Result.AutoSize := False;
  Result.Anchors := [akLeft, akTop, akRight];
  { Masked, because these are pasted in front of whoever happens to be in the
    room, and a technician is often in somebody else's office. }
  Result.EchoMode := emPassword;
end;

procedure TLetsAssistSettingsForm.BuildNetworkPage;
var
  SaveButton: TButton;
  VerifyButton: TButton;
begin
  AddLabel(FNetworkPanel, 'Rete privata NetBird', 18, True);
  AddLabel(FNetworkPanel,
    'LetsAssist usa il tuo account NetBird per mettere i due computer ' +
    'nella stessa rete privata. Le credenziali restano su questo computer, ' +
    'protette, e non vengono mai inviate al servizio di rendezvous.', 44);

  AddLabel(FNetworkPanel, 'Personal Access Token', 104, True);
  AddLabel(FNetworkPanel,
    'Consigliato. Non lascia mai questo computer: LetsAssist lo usa per ' +
    'creare una chiave nuova a ogni sessione, valida una volta sola e ' +
    'per pochi minuti.', 126);
  FTokenEdit := AddSecretEdit(FNetworkPanel, 176);

  AddLabel(FNetworkPanel, 'Setup key', 222, True);
  AddLabel(FNetworkPanel,
    'Alternativa, usata solo se non c''e'' un token. E'' una chiave di ' +
    'lunga durata che raggiunge ogni computer assistito: se trapela, ' +
    'chiunque puo'' entrare nella tua rete.', 244);
  FSetupKeyEdit := AddSecretEdit(FNetworkPanel, 294);

  AddLabel(FNetworkPanel,
    'Server di gestione (vuoto per il cloud NetBird)', 336);
  FManagementEdit := TEdit.Create(Self);
  FManagementEdit.Parent := FNetworkPanel;
  FManagementEdit.Left := SIDE_MARGIN;
  FManagementEdit.Top := 356;
  FManagementEdit.Width := 300;
  FManagementEdit.Height := FIELD_HEIGHT;
  FManagementEdit.AutoSize := False;
  FManagementEdit.Anchors := [akLeft, akTop];

  VerifyButton := TButton.Create(Self);
  VerifyButton.Parent := FNetworkPanel;
  VerifyButton.Caption := 'Verifica';
  VerifyButton.Width := 110;
  VerifyButton.Height := 34;
  VerifyButton.Left := SIDE_MARGIN + 320;
  VerifyButton.Top := 355;
  VerifyButton.Anchors := [akLeft, akTop];
  VerifyButton.OnClick := @VerifyClicked;

  SaveButton := TButton.Create(Self);
  SaveButton.Parent := FNetworkPanel;
  SaveButton.Caption := 'Salva';
  SaveButton.Width := 110;
  SaveButton.Height := 34;
  SaveButton.Left := SIDE_MARGIN + 440;
  SaveButton.Top := 355;
  SaveButton.Anchors := [akLeft, akTop];
  SaveButton.OnClick := @SaveClicked;

  FStatusLabel := AddLabel(FNetworkPanel, '', 396);
end;

procedure TLetsAssistSettingsForm.BuildDiagnosticsPage;
begin
  AddLabel(FDiagnosticsPanel, 'Diagnostica', 18, True);
  AddLabel(FDiagnosticsPanel,
    'Comandi di prova e registro. Serve per lo sviluppo: la maggior parte ' +
    'di queste opzioni sparira'' quando non serviranno piu''.', 44);

  FDiagnosticsButton := TButton.Create(Self);
  FDiagnosticsButton.Parent := FDiagnosticsPanel;
  FDiagnosticsButton.Caption := 'Apri la diagnostica';
  FDiagnosticsButton.Left := SIDE_MARGIN;
  FDiagnosticsButton.Top := 100;
  FDiagnosticsButton.Width := 200;
  FDiagnosticsButton.Height := 34;
  FDiagnosticsButton.OnClick := @DiagnosticsClicked;
end;

procedure TLetsAssistSettingsForm.MenuChanged(ASender: TObject;
  AUser: Boolean);
begin
  FNetworkPanel.Visible := FMenu.ItemIndex = 0;
  FDiagnosticsPanel.Visible := FMenu.ItemIndex = 1;
end;

procedure TLetsAssistSettingsForm.DiagnosticsClicked(ASender: TObject);
begin
  if Assigned(FOnShowDiagnostics) then
    FOnShowDiagnostics(Self);
end;

function TLetsAssistSettingsForm.CurrentSettings: TNetBirdSettings;
begin
  Result := Default(TNetBirdSettings);
  Result.PersonalAccessToken := Trim(FTokenEdit.Text);
  Result.SetupKey := Trim(FSetupKeyEdit.Text);
  Result.ManagementUrl := Trim(FManagementEdit.Text);
end;

procedure TLetsAssistSettingsForm.ReportStatus(const AText: string);
begin
  FStatusLabel.Caption := AText;
end;

procedure TLetsAssistSettingsForm.VerifyClicked(ASender: TObject);
begin
  if Assigned(FOnVerifyToken) then
    FOnVerifyToken(Self)
  else
    ReportStatus('La verifica non e'' disponibile in questa versione.');
end;

procedure TLetsAssistSettingsForm.SaveClicked(ASender: TObject);
var
  Values: TNetBirdSettings;
begin
  Values := CurrentSettings;
  try
    FSettings.Save(Values);
    if Values.PersonalAccessToken <> '' then
      ReportStatus('Salvato. Verra'' usato il token per creare una chiave ' +
        'nuova a ogni sessione.')
    else if Values.SetupKey <> '' then
      ReportStatus('Salvato. Verra'' usata la setup key inserita a mano.')
    else
      ReportStatus('Salvato. Senza credenziali i due computer potranno ' +
        'collegarsi solo sulla stessa rete locale.');
  except
    on E: Exception do
      ReportStatus('Non salvato: ' + E.Message);
  end;
end;

procedure TLetsAssistSettingsForm.ShowPage(APage: TSettingsPage);
var
  Stored: TNetBirdSettings;
begin
  if FSettings.Load(Stored) then
  begin
    FTokenEdit.Text := Stored.PersonalAccessToken;
    FSetupKeyEdit.Text := Stored.SetupKey;
    FManagementEdit.Text := Stored.ManagementUrl;
  end;
  FMenu.ItemIndex := Ord(APage);
  MenuChanged(nil, False);
  ReportStatus('');
  Show;
  BringToFront;
end;

end.
