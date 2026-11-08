unit PasswordPromptForm;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  GuiLayout,
  ExtCtrls,
  Controls,
  LetsAssistCrypto,
  LetsAssistStrings,
  {$IFDEF WINDOWS}LetsAssistTheme,{$ENDIF}
  Forms,
  Graphics,
  StdCtrls,
  ShellMetrics,
  SysUtils;

type
  TPasswordPromptValid = function:Boolean of object;
  { The temporary password is asked for here rather than on the main page, and
    only once the peer has answered, agreed a protocol version and sent its
    authentication nonce. Before that moment there is nothing to authenticate
    against: an address that is not listening, or a peer that speaks something
    else, would have the operator type a secret into the void.

    The view is loaded from a standard LCL form resource. }
  TPasswordPromptForm = class(TForm)
    ValidityTimer:TTimer;
    FCancelButton: TButton;
    FConfirmButton: TButton;
    FHintLabel: TLabel;
    FPasswordEdit: TEdit;
    FPasswordField: TPanel;
    FPromptLabel: TLabel;
    procedure CheckValidity(Sender:TObject);
    procedure CancelClicked(ASender: TObject);
    procedure ConfirmClicked(ASender: TObject);
    procedure PasswordChanged(ASender: TObject);
    procedure PromptKeyDown(ASender: TObject; var AKey: Word;
      AShift: TShiftState);
    procedure GuiShown(Sender: TObject);
    procedure GuiResized(Sender: TObject);
  protected
    procedure DoAutoAdjustLayout(const AMode: TLayoutAdjustmentPolicy;
      const AXProportion, AYProportion: Double); override;
  public
    StillValid:TPasswordPromptValid;
    constructor Create(AOwner: TComponent); override;
    function Password: string;
  end;

{ Shows the prompt centred on AOwnerForm and returns the typed password, or an
  empty string if the operator cancelled. APeerName names who is being
  authenticated, so the person can see they are answering the machine they
  meant to reach. }
function AskTemporaryPassword(AOwnerForm: TCustomForm;
  const APeerName: string; const APreviousProblem: string = '';
  AStillValid:TPasswordPromptValid=nil): string;

implementation

{$R *.lfm}

uses
  LCLType
  {$IFDEF WINDOWS},Windows{$ENDIF}
  {$IFDEF DARWIN},MacConnectButtonStyle,MacControlMetrics{$ENDIF}
  {$IFDEF LINUX},LinuxControlStyle{$ENDIF};

constructor TPasswordPromptForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  {$IFDEF WINDOWS}
  ApplyTheme(Self);
  {$ELSE}
  Color:=clWindow;Font.Color:=clWindowText;
  FPasswordField.Color:=clWindow;FPasswordEdit.Color:=clWindow;
  FPasswordEdit.Font.Color:=clWindowText;
  FPasswordEdit.PasswordChar:='*';
  {$IFDEF LINUX}
  { About 10 logical pixels for the black-circle glyph, independent of theme. }
  FPasswordEdit.Font.Name:='DejaVu Sans';
  FPasswordEdit.Font.Height:=-14;
  {$ENDIF}
  {$ENDIF}
  PasswordChanged(nil);
end;

procedure TPasswordPromptForm.GuiShown(Sender: TObject);
begin
  GuiResized(nil);
  {$IFDEF LINUX}StyleLinuxButtons(Self);StyleLinuxPasswordMask(FPasswordEdit);{$ENDIF}
  {$IFDEF DARWIN}
  ApplyMacTextFocusStyle(Self);
  {$ENDIF}
  if FPasswordEdit.CanFocus then FPasswordEdit.SetFocus;
  {$IFDEF WINDOWS}
  { LCL PasswordChar is one byte; use a larger Unicode black circle in the
    native edit without changing the shared font size or field geometry. }
  SendMessageW(FPasswordEdit.Handle, EM_SETPASSWORDCHAR, $25CF, 0);
  FPasswordEdit.Invalidate;
  {$ENDIF}
end;
procedure TPasswordPromptForm.GuiResized(Sender: TObject);
begin
  if not Assigned(FPasswordEdit) then Exit;
  FPasswordField.Left := (ClientWidth - FPasswordField.Width) div 2;
  {$IFDEF LINUX}if FPasswordEdit.HandleAllocated then StyleLinuxPasswordMask(FPasswordEdit);{$ENDIF}
  CenterEdit(FPasswordEdit, FPasswordField);
  {$IFDEF WINDOWS}
  if FPasswordEdit.HandleAllocated then
    SendMessageW(FPasswordEdit.Handle, EM_SETPASSWORDCHAR, $25CF, 0);
  {$ENDIF}
  {$IFDEF DARWIN}
  { Keep the shared LFM dimensions, anchors and LCL DPI scaling.
    Only the native Cocoa painter differs from Windows. }
  FCancelButton.HandleNeeded;
  FConfirmButton.HandleNeeded;
  StyleMacConnectButton(FCancelButton);
  StyleMacConnectButton(FConfirmButton);
  {$ENDIF}
end;
procedure TPasswordPromptForm.DoAutoAdjustLayout(const AMode: TLayoutAdjustmentPolicy;
  const AXProportion, AYProportion: Double);
begin
  inherited DoAutoAdjustLayout(AMode, AXProportion, AYProportion);
  GuiResized(nil);
end;

function TPasswordPromptForm.Password: string;
begin
  Result := FPasswordEdit.Text;
end;

procedure TPasswordPromptForm.PasswordChanged(ASender: TObject);
var
  Fault: TTemporaryPasswordFault;
begin
  { The same rule the session applies, asked here so a mistyped code cannot
    reach it. The hint stays quiet while the field is still being filled in -
    there is nothing wrong with a password that is merely unfinished. }
  Fault := CheckTemporaryPassword(FPasswordEdit.Text);
  FConfirmButton.Enabled := Fault = tpfNone;
  case Fault of
    tpfAlphabet:
      FHintLabel.Caption :=
        StrPasswordAlphabetHint;
    tpfLength:
      if Length(Trim(FPasswordEdit.Text)) > TEMPORARY_PASSWORD_LENGTH then
        FHintLabel.Caption := StrPasswordLengthHint
      else
        FHintLabel.Caption := '';
  else
    FHintLabel.Caption := '';
  end;
end;

procedure TPasswordPromptForm.PromptKeyDown(ASender: TObject; var AKey: Word;
  AShift: TShiftState);
begin
  if (AKey = VK_RETURN) and FConfirmButton.Enabled then
  begin
    AKey := 0;
    ConfirmClicked(ASender);
  end;
end;

procedure TPasswordPromptForm.ConfirmClicked(ASender: TObject);
begin
  if Assigned(StillValid) and not StillValid() then begin ModalResult:=mrCancel;Exit;end;
  ModalResult := mrOk;
end;

procedure TPasswordPromptForm.CheckValidity(Sender:TObject);
begin
  if Assigned(StillValid) and not StillValid() then begin
    FPasswordEdit.Clear;ModalResult:=mrCancel;
  end;
end;

procedure TPasswordPromptForm.CancelClicked(ASender: TObject);
begin
  ModalResult := mrCancel;
end;

function AskTemporaryPassword(AOwnerForm: TCustomForm;
  const APeerName, APreviousProblem: string;AStillValid:TPasswordPromptValid): string;
var
  Prompt: TPasswordPromptForm;
begin
  Result := '';
  Prompt := TPasswordPromptForm.Create(AOwnerForm);
  try
    Prompt.StillValid:=AStillValid;Prompt.ValidityTimer.Enabled:=Assigned(AStillValid);
    if APreviousProblem <> '' then
      Prompt.FHintLabel.Caption := APreviousProblem;
    { Centred on the window that owns it rather than on the screen: the
      operator's attention is already on the main window, and a dialog that
      lands somewhere else has to be hunted for. }
    if Assigned(AOwnerForm) then
    begin
      Prompt.Left := AOwnerForm.Left +
        (AOwnerForm.Width - Prompt.Width) div 2;
      Prompt.Top := AOwnerForm.Top +
        (AOwnerForm.Height - Prompt.Height) div 2;
    end
    else
      Prompt.Position := poScreenCenter;
    if Prompt.ShowModal = mrOk then
      Result := Trim(Prompt.Password);
  finally
    Prompt.Free;
  end;
end;

end.
