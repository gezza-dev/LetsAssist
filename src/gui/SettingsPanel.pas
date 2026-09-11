unit SettingsPanel;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  Controls,
  ExtCtrls,
  Forms,
  Graphics,
  LetsAssistStrings,
  LetsAssistTheme,
  LetsAssistListeningPort,
  StdCtrls,
  SysUtils,
  WindowsNetBirdSettings;

{ The settings, as pages inside the main window.

  A panel and not a window. They were a second window at first, and a second
  window is the wrong shape for this: it has to be placed, raised, remembered
  and closed, and while it is up the machine is showing two LetsAssist windows
  to somebody who opened one. This fills the space between the header and the
  status bar, and the header button swaps it with the home page.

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
  TSettingsPage = (spGeneral, spNetwork, spDiagnostics);

  TPageVisitor = procedure(APage: TWinControl);

  TLetsAssistSettingsPanel = class(TPanel)
  private
    FDiagnosticsButton: TButton;
    FContent: TPanel;
    FDiagnosticsPage: TScrollBox;
    FGeneralPage: TScrollBox;
    { Where the next thing adopted onto the general page goes under. }
    FGeneralLast: TControl;
    FListeningPortEdit: TEdit;
    FSavePortButton: TButton;
    FPortStatus: TLabel;
    FFooter: TPanel;
    FManagementEdit: TEdit;
    FMenu: TListBox;
    FNetworkPage: TScrollBox;
    FOnShowDiagnostics: TNotifyEvent;
    FOnVerifyToken: TNotifyEvent;
    FSaveButton: TButton;
    FSettings: TWindowsNetBirdSettings;
    FStatusLabel: TLabel;
    FVerifyButton: TButton;
    { One field on screen, two credentials behind it.

      The technician chooses which of the two to use from a list, and the page
      shows the description and the field for that one only. Both values are
      kept - the one not on screen sits in FSetupKeyValue or FTokenValue -
      because choosing the other for a while must not throw away what was
      typed for this one. }
    FMethodCombo: TComboBox;
    FMethodDescription: TLabel;
    FCredentialEdit: TEdit;
    FSetupKeyValue: string;
    FTokenValue: string;
    FShownCredential: TNetBirdCredential;
    procedure BuildFooter;
    procedure SavePortClicked(ASender: TObject);
    procedure BuildGeneralPage;
    procedure BuildNetworkPage;
    procedure BuildDiagnosticsPage;
    procedure DiagnosticsClicked(ASender: TObject);
    procedure MenuChanged(ASender: TObject; AUser: Boolean);
    procedure MethodChanged(ASender: TObject);
    procedure CheckCaptionClicked(ASender: TObject);
    { Puts what is on screen back into its slot. }
    procedure StashShownCredential;
    { Brings a credential onto the screen: its description and its value. }
    procedure ShowCredential(AValue: TNetBirdCredential);
    procedure SaveClicked(ASender: TObject);
    procedure VerifyClicked(ASender: TObject);
    procedure StackUnder(AControl: TControl; AParent: TWinControl;
      APrevious: TControl; AGap: Integer);
    function AddLabel(AParent: TWinControl; const AText: string;
      APrevious: TControl; AGap: Integer; ABold: Boolean = False): TLabel;
    function AddEdit(AParent: TWinControl; APrevious: TControl): TEdit;
    function AddSecretEdit(AParent: TWinControl; APrevious: TControl): TEdit;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { Loads what is stored and brings the panel out from behind the home
      page. }
    procedure ShowPage(APage: TSettingsPage);
    { What the network page currently holds, whether or not it was saved. }
    function CurrentSettings: TNetBirdSettings;
    procedure ReportStatus(const AText: string);
    { Hands each page to the caller, so a test can check that every control on
      every page fits inside the page it belongs to and clears the ones beside
      it. Both have failed here, and neither was noticed until a person looked
      at the screen. }
    procedure EachPage(ACallback: TPageVisitor);
    { Puts a control the main window owns onto the general page, under a
      caption of its own.

      Adopted rather than rebuilt, for the reason the diagnostics window was
      built that way: the main form still owns these three and every handler
      that reads them keeps working. Only their parent changes. }
    procedure AdoptOnGeneralPage(AControl: TControl; const ACaption: string);
    { The same, for a control that carries its own caption beside it - a
      check box, whose text Windows draws in a colour of its own choosing and
      not in one this application can set. }
    procedure AdoptCheckOnGeneralPage(ACheck: TControl;
      const ACaption: string);
    property OnShowDiagnostics: TNotifyEvent read FOnShowDiagnostics
      write FOnShowDiagnostics;
    { Raised when the technician asks whether the credentials work. Checking
      them means talking to NetBird, which is not this panel's business. }
    property OnVerifyToken: TNotifyEvent read FOnVerifyToken
      write FOnVerifyToken;
  end;

{ Where the settings live, beside the device identity. }
function NetBirdSettingsPath: string;
function ListeningPortSettingsPath: string;

implementation

const
  MENU_WIDTH = 170;
  SIDE_MARGIN = 20;
  FIELD_HEIGHT = 32;
  BUTTON_WIDTH = 120;
  BUTTON_HEIGHT = 34;
  BUTTON_GAP = 12;
  LINE_GAP = 6;
  BLOCK_GAP = 14;
  { Room for a scroll bar, so text never runs underneath one. }
  SCROLLBAR_ALLOWANCE = 24;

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

constructor TLetsAssistSettingsPanel.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  BevelOuter := bvNone;
  Color := THEME_SURFACE;
  ParentColor := False;
  Visible := False;

  FSettings := TWindowsNetBirdSettings.Create(NetBirdSettingsPath);

  FMenu := TListBox.Create(Self);
  FMenu.Parent := Self;
  FMenu.Align := alLeft;
  FMenu.Width := MENU_WIDTH;
  FMenu.Items.Add(StrMenuGeneral);
  FMenu.Items.Add(StrMenuNetwork);
  FMenu.Items.Add(StrMenuDiagnostics);
  FMenu.OnSelectionChange := @MenuChanged;

  { The pages and their action strip live inside a container beside the menu,
    not beside it in the same breath: an alBottom control is given the whole
    width of its parent whatever order it was created in, so a strip placed
    directly here would run underneath the menu as well. }
  FContent := TPanel.Create(Self);
  FContent.Parent := Self;
  FContent.Align := alClient;
  FContent.BevelOuter := bvNone;
  FContent.Color := THEME_SURFACE;
  FContent.ParentColor := False;

  BuildFooter;

  { Scrolling, so a page that outgrows the space it is given - a longer
    explanation, a larger system font - stays reachable rather than having its
    lower half cut off. The page cannot grow instead: it is the size the main
    window leaves between its header and its status bar. }
  FGeneralPage := TScrollBox.Create(Self);
  FGeneralPage.Parent := FContent;
  FGeneralPage.Align := alClient;
  FGeneralPage.BorderStyle := bsNone;
  FGeneralPage.HorzScrollBar.Visible := False;

  FNetworkPage := TScrollBox.Create(Self);
  FNetworkPage.Parent := FContent;
  FNetworkPage.Align := alClient;
  FNetworkPage.BorderStyle := bsNone;
  FNetworkPage.HorzScrollBar.Visible := False;

  FDiagnosticsPage := TScrollBox.Create(Self);
  FDiagnosticsPage.Parent := FContent;
  FDiagnosticsPage.Align := alClient;
  FDiagnosticsPage.BorderStyle := bsNone;
  FDiagnosticsPage.HorzScrollBar.Visible := False;
  FDiagnosticsPage.Visible := False;

  BuildGeneralPage;
  BuildNetworkPage;
  BuildDiagnosticsPage;
  FMenu.ItemIndex := 0;
  ApplyTheme(Self);
end;

destructor TLetsAssistSettingsPanel.Destroy;
begin
  FSettings.Free;
  inherited Destroy;
end;

{ Places AControl below APrevious, across the width of the page. }
procedure TLetsAssistSettingsPanel.StackUnder(AControl: TControl;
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

function TLetsAssistSettingsPanel.AddLabel(AParent: TWinControl;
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

function TLetsAssistSettingsPanel.AddEdit(AParent: TWinControl;
  APrevious: TControl): TEdit;
begin
  Result := TEdit.Create(Self);
  Result.Parent := AParent;
  Result.AutoSize := False;
  Result.Height := FIELD_HEIGHT;
  StackUnder(Result, AParent, APrevious, LINE_GAP);
end;

function TLetsAssistSettingsPanel.AddSecretEdit(AParent: TWinControl;
  APrevious: TControl): TEdit;
begin
  Result := AddEdit(AParent, APrevious);
  { Masked, because these are pasted in front of whoever happens to be in the
    room, and a technician is often in somebody else's office. }
  Result.EchoMode := emPassword;
end;

{ The actions sit in a strip of their own, below the page rather than in it.

  They used to be at the end of the scrolling text, and there they were the
  first thing to fall below the fold: the page is taller than the space the
  window can give it, so Salva could only be reached by scrolling down to it.
  An explanation is worth scrolling for; the button that saves is not. }
procedure TLetsAssistSettingsPanel.BuildFooter;
var
  Rule: TShape;
begin
  FFooter := TPanel.Create(Self);
  FFooter.Parent := FContent;
  FFooter.Align := alBottom;
  { Its height follows what is in it, so a status message that wraps onto a
    third line pushes the strip taller instead of printing across the
    buttons. }
  FFooter.AutoSize := True;
  FFooter.BevelOuter := bvNone;
  FFooter.Color := THEME_SURFACE;
  FFooter.ParentColor := False;

  Rule := TShape.Create(Self);
  Rule.Parent := FFooter;
  Rule.Align := alTop;
  Rule.Height := 1;
  Rule.Pen.Color := clSilver;
  Rule.Brush.Color := clSilver;

  { Above the buttons rather than beside them, so a sentence has the whole
    width and does not have to be written short enough to fit a gap. }
  FStatusLabel := TLabel.Create(Self);
  FStatusLabel.Parent := FFooter;
  FStatusLabel.WordWrap := True;
  FStatusLabel.AutoSize := True;
  FStatusLabel.AnchorSideLeft.Control := FFooter;
  FStatusLabel.AnchorSideLeft.Side := asrLeft;
  FStatusLabel.BorderSpacing.Left := SIDE_MARGIN;
  FStatusLabel.AnchorSideRight.Control := FFooter;
  FStatusLabel.AnchorSideRight.Side := asrRight;
  FStatusLabel.BorderSpacing.Right := SIDE_MARGIN;
  FStatusLabel.AnchorSideTop.Control := Rule;
  FStatusLabel.AnchorSideTop.Side := asrBottom;
  FStatusLabel.BorderSpacing.Top := BLOCK_GAP;
  FStatusLabel.Anchors := [akLeft, akTop, akRight];

  FSaveButton := TButton.Create(Self);
  FSaveButton.Parent := FFooter;
  FSaveButton.Caption := StrSaveButton;
  FSaveButton.AutoSize := False;
  FSaveButton.Width := BUTTON_WIDTH;
  FSaveButton.Height := BUTTON_HEIGHT;
  FSaveButton.OnClick := @SaveClicked;
  FSaveButton.AnchorSideRight.Control := FFooter;
  FSaveButton.AnchorSideRight.Side := asrRight;
  FSaveButton.BorderSpacing.Right := SIDE_MARGIN;
  FSaveButton.AnchorSideTop.Control := FStatusLabel;
  FSaveButton.AnchorSideTop.Side := asrBottom;
  FSaveButton.BorderSpacing.Top := LINE_GAP;
  FSaveButton.BorderSpacing.Bottom := SIDE_MARGIN;
  FSaveButton.Anchors := [akRight, akTop];
end;

{ The choices a person actually makes, as opposed to the ones a developer
  makes. Which screen to share, how much of the connection to spend on it, and
  - while this is being built - whether to answer for the assisted user.

  Empty until the main window hands its three controls over, which is why the
  page carries its explanation and nothing else of its own. }
procedure TLetsAssistSettingsPanel.BuildGeneralPage;
var Last: TControl;
begin
  FGeneralLast := AddLabel(FGeneralPage, StrGeneralPageIntro, FGeneralPage,
    SIDE_MARGIN);
  Last := AddLabel(FGeneralPage, StrListeningPort, FGeneralLast, BLOCK_GAP);
  FListeningPortEdit := AddEdit(FGeneralPage, Last);
  FListeningPortEdit.Name := 'ListeningPortEdit';
  FListeningPortEdit.MaxLength := 5;
  FListeningPortEdit.NumbersOnly := True;
  FListeningPortEdit.Text := IntToStr(DEFAULT_LETSASSIST_PORT);
  FSavePortButton := TButton.Create(Self);
  FSavePortButton.Parent := FGeneralPage;
  FSavePortButton.Name := 'SaveListeningPortButton';
  FSavePortButton.Caption := StrSavePort;
  FSavePortButton.SetBounds(0, 0, BUTTON_WIDTH, BUTTON_HEIGHT);
  StackUnder(FSavePortButton, FGeneralPage, FListeningPortEdit, LINE_GAP);
  FSavePortButton.Anchors := [akLeft, akTop];
  FSavePortButton.OnClick := @SavePortClicked;
  FPortStatus := AddLabel(FGeneralPage,
    StrPortRestartHint, FSavePortButton, LINE_GAP);
  FGeneralLast := FPortStatus;
  try
    FListeningPortEdit.Text := IntToStr(LoadListeningPort(ListeningPortSettingsPath));
  except
    on E: Exception do FPortStatus.Caption := Format(StrPortReadError, [E.Message]);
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

procedure TLetsAssistSettingsPanel.BuildNetworkPage;
var
  Last: TControl;
begin
  { No page heading: the menu entry beside it already says Network, and a
    line that repeats it is a line the page cannot spare. }
  Last := AddLabel(FNetworkPage,
    StrNetworkPageIntro, FNetworkPage, SIDE_MARGIN);

  Last := AddLabel(FNetworkPage, StrSignInMethod, Last, BLOCK_GAP, True);

  { A list rather than two blocks, so the page carries one description and
    one field at a time. Two credentials laid out one under the other read as
    two things to fill in, and they are not: they are two ways of doing one
    thing, and the technician picks one. }
  FMethodCombo := TThemeComboBox.Create(Self);
  FMethodCombo.Parent := FNetworkPage;
  FMethodCombo.Style := csDropDownList;
  FMethodCombo.Items.Add('Personal Access Token');
  FMethodCombo.Items.Add('Setup key');
  FMethodCombo.ItemIndex := 0;
  FMethodCombo.OnChange := @MethodChanged;
  StackUnder(FMethodCombo, FNetworkPage, Last, LINE_GAP);

  FMethodDescription := AddLabel(FNetworkPage, '', FMethodCombo, LINE_GAP);
  FCredentialEdit := AddSecretEdit(FNetworkPage, FMethodDescription);

  { Beside the credential it checks, not in the strip with Salva. Verifica
    is about the token - a call to the API says whether it is valid and
    carries the role that minting keys needs, at no cost. A setup key cannot
    be checked without being used: enrolling a peer spends one of its uses
    and leaves a machine in the NetBird panel that nobody asked for. So the
    button is off while the setup key is chosen, rather than pretending. }
  FVerifyButton := TButton.Create(Self);
  FVerifyButton.Parent := FNetworkPage;
  FVerifyButton.Caption := StrCheckButton;
  FVerifyButton.AutoSize := False;
  FVerifyButton.Width := BUTTON_WIDTH;
  FVerifyButton.Height := BUTTON_HEIGHT;
  FVerifyButton.OnClick := @VerifyClicked;
  FVerifyButton.AnchorSideLeft.Control := FNetworkPage;
  FVerifyButton.AnchorSideLeft.Side := asrLeft;
  FVerifyButton.BorderSpacing.Left := SIDE_MARGIN;
  FVerifyButton.AnchorSideTop.Control := FCredentialEdit;
  FVerifyButton.AnchorSideTop.Side := asrBottom;
  FVerifyButton.BorderSpacing.Top := LINE_GAP;
  FVerifyButton.Anchors := [akLeft, akTop];

  FShownCredential := ncPersonalAccessToken;
  ShowCredential(ncPersonalAccessToken);

  Last := AddLabel(FNetworkPage,
    StrManagementServer, FVerifyButton, BLOCK_GAP);
  FManagementEdit := AddEdit(FNetworkPage, Last);
  { So the last field does not sit flush against the strip below it. }
  FManagementEdit.BorderSpacing.Bottom := LINE_GAP;
end;

procedure TLetsAssistSettingsPanel.BuildDiagnosticsPage;
var
  Last: TControl;
begin
  Last := AddLabel(FDiagnosticsPage,
    StrDiagnosticsPageIntro, FDiagnosticsPage, SIDE_MARGIN);

  FDiagnosticsButton := TButton.Create(Self);
  FDiagnosticsButton.Parent := FDiagnosticsPage;
  FDiagnosticsButton.Caption := StrOpenDiagnosticsButton;
  FDiagnosticsButton.AutoSize := False;
  FDiagnosticsButton.Width := 220;
  FDiagnosticsButton.Height := BUTTON_HEIGHT;
  FDiagnosticsButton.OnClick := @DiagnosticsClicked;
  FDiagnosticsButton.AnchorSideLeft.Control := FDiagnosticsPage;
  FDiagnosticsButton.AnchorSideLeft.Side := asrLeft;
  FDiagnosticsButton.BorderSpacing.Left := SIDE_MARGIN;
  FDiagnosticsButton.AnchorSideTop.Control := Last;
  FDiagnosticsButton.AnchorSideTop.Side := asrBottom;
  FDiagnosticsButton.BorderSpacing.Top := BLOCK_GAP;
  FDiagnosticsButton.Anchors := [akLeft, akTop];
end;

{ The strip belongs to the network page. The diagnostics page has one button
  of its own and nothing to save, so leaving it up would offer two actions
  that do not apply to what is on screen. }
procedure TLetsAssistSettingsPanel.MenuChanged(ASender: TObject;
  AUser: Boolean);
begin
  FGeneralPage.Visible := FMenu.ItemIndex = 0;
  FNetworkPage.Visible := FMenu.ItemIndex = 1;
  FDiagnosticsPage.Visible := FMenu.ItemIndex = 2;
  { The Save button belongs to the credentials and to nothing else. }
  FFooter.Visible := FMenu.ItemIndex = 1;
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
  StashShownCredential;
  if FMethodCombo.ItemIndex = 0 then
    ShowCredential(ncPersonalAccessToken)
  else
    ShowCredential(ncSetupKey);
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

procedure TLetsAssistSettingsPanel.EachPage(ACallback: TPageVisitor);
begin
  ACallback(FGeneralPage);
  ACallback(FNetworkPage);
  ACallback(FDiagnosticsPage);
end;

procedure TLetsAssistSettingsPanel.AdoptOnGeneralPage(AControl: TControl;
  const ACaption: string);
var
  Caption_: TLabel;
begin
  if not Assigned(AControl) then
    Exit;
  Caption_ := AddLabel(FGeneralPage, ACaption, FGeneralLast, BLOCK_GAP);
  AControl.Parent := FGeneralPage;
  AControl.Anchors := [akLeft, akTop];
  StackUnder(AControl, FGeneralPage, Caption_, LINE_GAP);
  AControl.AnchorSideRight.Control := nil;
  AControl.Anchors := [akLeft, akTop];
  AControl.Width := 420;
  AControl.Height := FIELD_HEIGHT;
  AControl.Visible := True;
  FGeneralLast := AControl;
end;

procedure TLetsAssistSettingsPanel.AdoptCheckOnGeneralPage(ACheck: TControl;
  const ACaption: string);
var
  Caption_: TLabel;
begin
  if not Assigned(ACheck) then
    Exit;
  ACheck.Parent := FGeneralPage;
  ACheck.Anchors := [akLeft, akTop];
  ACheck.AnchorSideLeft.Control := FGeneralPage;
  ACheck.AnchorSideLeft.Side := asrLeft;
  ACheck.BorderSpacing.Left := SIDE_MARGIN;
  ACheck.AnchorSideTop.Control := FGeneralLast;
  if FGeneralLast = FGeneralPage then
    ACheck.AnchorSideTop.Side := asrTop
  else
    ACheck.AnchorSideTop.Side := asrBottom;
  ACheck.BorderSpacing.Top := 2 * BLOCK_GAP;
  ACheck.Width := 20;
  ACheck.Height := 20;
  ACheck.Visible := True;
  { The text beside the box rather than on it. Windows draws a themed check
    box's own caption in the theme's colour, which on a dark panel is dark on
    dark - the setting was there and unreadable. A label is painted by this
    application and can be told what colour to be. }
  Caption_ := TLabel.Create(Self);
  Caption_.Parent := FGeneralPage;
  Caption_.Caption := ACaption;
  Caption_.WordWrap := True;
  Caption_.Font.Color := THEME_TEXT;
  Caption_.Cursor := crHandPoint;
  Caption_.AnchorSideLeft.Control := ACheck;
  Caption_.AnchorSideLeft.Side := asrRight;
  Caption_.BorderSpacing.Left := LINE_GAP;
  Caption_.AnchorSideTop.Control := ACheck;
  Caption_.AnchorSideTop.Side := asrTop;
  Caption_.AnchorSideRight.Control := FGeneralPage;
  Caption_.AnchorSideRight.Side := asrRight;
  Caption_.BorderSpacing.Right := SIDE_MARGIN + SCROLLBAR_ALLOWANCE;
  Caption_.Anchors := [akLeft, akTop, akRight];
  Caption_.OnClick := @CheckCaptionClicked;
  Caption_.Tag := PtrInt(ACheck);
  FGeneralLast := ACheck;
end;

{ Clicking the words does what clicking the box does, which is what a person
  expects of a caption that sits beside one. }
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
    if Stored.Preferred = ncPersonalAccessToken then
      FMethodCombo.ItemIndex := 0
    else
      FMethodCombo.ItemIndex := 1;
    ShowCredential(Stored.Preferred);
  end;
  FMenu.ItemIndex := Ord(APage);
  MenuChanged(nil, False);
  { An empty field says nothing was ever saved. Something was saved and cannot
    be read back is a different thing, and the technician is the only one who
    can do anything about it. Saying so is what was missing when a credential
    was stored, confirmed, and quietly gone by the next start. }
  if (not Readable) and FileExists(NetBirdSettingsPath) then
    ReportStatus(StrCredentialsUnreadable)
  else
    ReportStatus('');
  Visible := True;
  BringToFront;
end;

end.
