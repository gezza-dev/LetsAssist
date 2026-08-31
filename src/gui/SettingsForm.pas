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
  is a small set of deliberate sizes, and a form designer lets those drift back
  to the default on the next edit.

  Everything is stacked by anchoring rather than by arithmetic. Positions
  written as numbers are how this page first came to print its explanations
  straight through the fields underneath them: a label that wraps onto a third
  line is taller than whoever placed the next control believed, and asking a
  label how tall it is before the layout has run gives the height of one line.
  Anchoring hands the measuring to the layout engine, which does it after
  everything is realised, at whatever scaling and font the machine has. }

type
  TSettingsPage = (spNetwork, spDiagnostics);

  TPageVisitor = procedure(APage: TWinControl);

  TLetsAssistSettingsForm = class(TForm)
  private
    FDiagnosticsButton: TButton;
    FDiagnosticsPanel: TScrollBox;
    FManagementEdit: TEdit;
    FMenu: TListBox;
    FNetworkPanel: TScrollBox;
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
    procedure StackUnder(AControl: TControl; AParent: TWinControl;
      APrevious: TControl; AGap: Integer);
    function AddLabel(AParent: TWinControl; const AText: string;
      APrevious: TControl; AGap: Integer; ABold: Boolean = False): TLabel;
    function AddEdit(AParent: TWinControl; APrevious: TControl): TEdit;
    function AddSecretEdit(AParent: TWinControl; APrevious: TControl): TEdit;
    function AddButton(AParent: TWinControl; const ACaption: string;
      APrevious, ALeftOf: TControl; AHandler: TNotifyEvent): TButton;
  public
    constructor CreateNew(AOwner: TComponent; ADummy: Integer = 0); override;
    destructor Destroy; override;
    { Loads what is stored and shows the window. }
    procedure ShowPage(APage: TSettingsPage);
    { What the network page currently holds, whether or not it was saved. }
    function CurrentSettings: TNetBirdSettings;
    procedure ReportStatus(const AText: string);
    { Hands each page to the caller, so a test can check that every control on
      every page fits inside the page it belongs to and clears the ones beside
      it. Both have failed here, and neither was noticed until a person looked
      at the screen. }
    procedure EachPage(ACallback: TPageVisitor);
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
  SHELL_HEIGHT = 540;
  MENU_WIDTH = 170;
  SIDE_MARGIN = 20;
  FIELD_HEIGHT = 32;
  BUTTON_WIDTH = 120;
  BUTTON_HEIGHT = 34;
  LINE_GAP = 6;
  BLOCK_GAP = 18;
  { Room for a scroll bar, so text never runs underneath one. }
  SCROLLBAR_ALLOWANCE = 24;

function NetBirdSettingsPath: string;
begin
  Result := IncludeTrailingPathDelimiter(
    GetEnvironmentVariable('LOCALAPPDATA')) + 'LetsAssist' +
    DirectorySeparator + 'netbird-v1.txt';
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

  { Scrolling, so a page that outgrows the window - a longer explanation, a
    larger system font, a smaller screen - stays reachable rather than having
    its lower half cut off. }
  FNetworkPanel := TScrollBox.Create(Self);
  FNetworkPanel.Parent := Self;
  FNetworkPanel.Align := alClient;
  FNetworkPanel.BorderStyle := bsNone;

  FDiagnosticsPanel := TScrollBox.Create(Self);
  FDiagnosticsPanel.Parent := Self;
  FDiagnosticsPanel.Align := alClient;
  FDiagnosticsPanel.BorderStyle := bsNone;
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

{ Places AControl below APrevious, across the width of the page. }
procedure TLetsAssistSettingsForm.StackUnder(AControl: TControl;
  AParent: TWinControl; APrevious: TControl; AGap: Integer);
begin
  AControl.AnchorSideLeft.Control := AParent;
  AControl.AnchorSideLeft.Side := asrLeft;
  AControl.BorderSpacing.Left := SIDE_MARGIN;
  AControl.AnchorSideRight.Control := AParent;
  AControl.AnchorSideRight.Side := asrRight;
  AControl.BorderSpacing.Right := SIDE_MARGIN + SCROLLBAR_ALLOWANCE;
  AControl.AnchorSideTop.Control := APrevious;
  if APrevious = AParent then
    AControl.AnchorSideTop.Side := asrTop
  else
    AControl.AnchorSideTop.Side := asrBottom;
  AControl.BorderSpacing.Top := AGap;
  AControl.Anchors := [akLeft, akTop, akRight];
end;

function TLetsAssistSettingsForm.AddLabel(AParent: TWinControl;
  const AText: string; APrevious: TControl; AGap: Integer;
  ABold: Boolean): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := AParent;
  Result.WordWrap := True;
  Result.AutoSize := True;
  if ABold then
    Result.Font.Style := [fsBold];
  Result.Caption := AText;
  StackUnder(Result, AParent, APrevious, AGap);
end;

function TLetsAssistSettingsForm.AddEdit(AParent: TWinControl;
  APrevious: TControl): TEdit;
begin
  Result := TEdit.Create(Self);
  Result.Parent := AParent;
  Result.AutoSize := False;
  Result.Height := FIELD_HEIGHT;
  StackUnder(Result, AParent, APrevious, LINE_GAP);
end;

function TLetsAssistSettingsForm.AddSecretEdit(AParent: TWinControl;
  APrevious: TControl): TEdit;
begin
  Result := AddEdit(AParent, APrevious);
  { Masked, because these are pasted in front of whoever happens to be in the
    room, and a technician is often in somebody else's office. }
  Result.EchoMode := emPassword;
end;

function TLetsAssistSettingsForm.AddButton(AParent: TWinControl;
  const ACaption: string; APrevious, ALeftOf: TControl;
  AHandler: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Self);
  Result.Parent := AParent;
  Result.Caption := ACaption;
  Result.AutoSize := False;
  Result.Width := BUTTON_WIDTH;
  Result.Height := BUTTON_HEIGHT;
  Result.OnClick := AHandler;
  if ALeftOf = nil then
  begin
    Result.AnchorSideLeft.Control := AParent;
    Result.AnchorSideLeft.Side := asrLeft;
    Result.BorderSpacing.Left := SIDE_MARGIN;
    Result.AnchorSideTop.Control := APrevious;
    Result.AnchorSideTop.Side := asrBottom;
    Result.BorderSpacing.Top := BLOCK_GAP;
  end
  else
  begin
    { Beside the one before it, and level with it. }
    Result.AnchorSideLeft.Control := ALeftOf;
    Result.AnchorSideLeft.Side := asrRight;
    Result.BorderSpacing.Left := 12;
    Result.AnchorSideTop.Control := ALeftOf;
    Result.AnchorSideTop.Side := asrTop;
  end;
  Result.Anchors := [akLeft, akTop];
end;

procedure TLetsAssistSettingsForm.BuildNetworkPage;
var
  Buttons: TControl;
  Last: TControl;
begin
  Last := AddLabel(FNetworkPanel, 'Rete privata NetBird', FNetworkPanel,
    SIDE_MARGIN, True);
  Last := AddLabel(FNetworkPanel,
    'LetsAssist usa il tuo account NetBird per mettere i due computer ' +
    'nella stessa rete privata. Le credenziali restano su questo computer, ' +
    'protette, e non vengono mai inviate al servizio di rendezvous.',
    Last, LINE_GAP);

  Last := AddLabel(FNetworkPanel, 'Setup key', Last, BLOCK_GAP, True);
  Last := AddLabel(FNetworkPanel,
    'La strada normale. Creala dal pannello NetBird come chiave riusabile ' +
    'ed effimera, assegnandole un gruppo ristretto e una scadenza breve. ' +
    'Raggiunge ogni computer assistito, quindi il gruppo che le assegni ' +
    'decide quanto vale se trapela.', Last, LINE_GAP);
  FSetupKeyEdit := AddSecretEdit(FNetworkPanel, Last);

  Last := AddLabel(FNetworkPanel, 'Personal Access Token (alternativa)',
    FSetupKeyEdit, BLOCK_GAP, True);
  Last := AddLabel(FNetworkPanel,
    'Non lascia mai questo computer: LetsAssist lo usa per creare una ' +
    'chiave nuova a ogni sessione, valida una volta sola e per pochi ' +
    'minuti. In cambio richiede il ruolo Admin, e chi se ne impossessasse ' +
    'avrebbe il controllo completo del tuo account NetBird. Lascialo vuoto ' +
    'se preferisci non correre quel rischio.', Last, LINE_GAP);
  FTokenEdit := AddSecretEdit(FNetworkPanel, Last);

  Last := AddLabel(FNetworkPanel,
    'Server di gestione (vuoto per il cloud NetBird)', FTokenEdit,
    BLOCK_GAP);
  FManagementEdit := AddEdit(FNetworkPanel, Last);

  Buttons := AddButton(FNetworkPanel, 'Verifica', FManagementEdit, nil,
    @VerifyClicked);
  AddButton(FNetworkPanel, 'Salva', FManagementEdit, Buttons, @SaveClicked);

  FStatusLabel := AddLabel(FNetworkPanel, '', Buttons, BLOCK_GAP);
end;

procedure TLetsAssistSettingsForm.BuildDiagnosticsPage;
var
  Last: TControl;
begin
  Last := AddLabel(FDiagnosticsPanel, 'Diagnostica', FDiagnosticsPanel,
    SIDE_MARGIN, True);
  Last := AddLabel(FDiagnosticsPanel,
    'Comandi di prova e registro. Serve per lo sviluppo: la maggior parte ' +
    'di queste opzioni sparira'' quando non servira'' piu''.', Last, LINE_GAP);

  FDiagnosticsButton := AddButton(FDiagnosticsPanel, 'Apri la diagnostica',
    Last, nil, @DiagnosticsClicked);
  FDiagnosticsButton.Width := 220;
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

procedure TLetsAssistSettingsForm.EachPage(ACallback: TPageVisitor);
begin
  ACallback(FNetworkPanel);
  ACallback(FDiagnosticsPanel);
end;

procedure TLetsAssistSettingsForm.VerifyClicked(ASender: TObject);
begin
  if Assigned(FOnVerifyToken) then
    FOnVerifyToken(Self)
  else
    ReportStatus('La verifica non e'' ancora disponibile.');
end;

procedure TLetsAssistSettingsForm.SaveClicked(ASender: TObject);
var
  Values: TNetBirdSettings;
begin
  Values := CurrentSettings;
  try
    FSettings.Save(Values);
    if Values.SetupKey <> '' then
      ReportStatus('Salvato. Verra'' usata la setup key.')
    else if Values.PersonalAccessToken <> '' then
      ReportStatus('Salvato. Verra'' usato il token per creare una chiave ' +
        'nuova a ogni sessione.')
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
