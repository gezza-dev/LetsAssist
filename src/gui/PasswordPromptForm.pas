unit PasswordPromptForm;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  CenteredEditField,
  Controls,
  LetsAssistCrypto,
  LetsAssistStrings,
  LetsAssistTheme,
  Forms,
  Graphics,
  StdCtrls,
  ShellMetrics,
  SysUtils;

type
  { The temporary password is asked for here rather than on the main page, and
    only once the peer has answered, agreed a protocol version and sent its
    authentication nonce. Before that moment there is nothing to authenticate
    against: an address that is not listening, or a peer that speaks something
    else, would have the operator type a secret into the void.

    Built in code rather than from a form file because it is four controls and
    a size, and the sizes here are deliberate - the entry is large and its
    text is large, which is exactly what a person copying an eight-character
    code off another screen needs. }
  TPasswordPromptForm = class(TForm)
  private
    FCancelButton: TButton;
    FConfirmButton: TButton;
    FHintLabel: TLabel;
    FPasswordEdit: TEdit;
    FPasswordField: TCenteredEditField;
    FPromptLabel: TLabel;
    procedure CancelClicked(ASender: TObject);
    procedure ConfirmClicked(ASender: TObject);
    procedure PasswordChanged(ASender: TObject);
    procedure PromptKeyDown(ASender: TObject; var AKey: Word;
      AShift: TShiftState);
  public
    constructor CreateNew(AOwner: TComponent; ADummy: Integer = 0); override;
    function Password: string;
  end;

{ Shows the prompt centred on AOwnerForm and returns the typed password, or an
  empty string if the operator cancelled. APeerName names who is being
  authenticated, so the person can see they are answering the machine they
  meant to reach. }
function AskTemporaryPassword(AOwnerForm: TCustomForm;
  const APeerName: string; const APreviousProblem: string = ''): string;

implementation

uses
  LCLType;

constructor TPasswordPromptForm.CreateNew(AOwner: TComponent;
  ADummy: Integer);
begin
  inherited CreateNew(AOwner, ADummy);
  if AOwner is TCustomForm then Font.Assign(TCustomForm(AOwner).Font);
  BorderStyle := bsDialog;
  Position := poDesigned;
  ClientWidth := 460;
  ClientHeight := 250;
  Caption := StrPasswordPromptCaption;

  FPromptLabel := TLabel.Create(Self);
  FPromptLabel.Parent := Self;
  FPromptLabel.AutoSize := False;
  FPromptLabel.Alignment := taCenter;
  FPromptLabel.Left := 24;
  FPromptLabel.Top := 24;
  FPromptLabel.Width := ClientWidth - 48;
  FPromptLabel.Height := 44;
  FPromptLabel.Anchors := [akLeft, akTop, akRight];
  FPromptLabel.WordWrap := True;
  FPromptLabel.Caption := StrPasswordPromptForRemote;

  FPasswordField := TCenteredEditField.Create(Self);
  FPasswordField.Parent := Self;
  FPasswordField.SetBounds(24, 76, (SHELL_WIDTH - 64 - 32) div 2,
    SHELL_ENTRY_HEIGHT);
  FPasswordField.AnchorHorizontalCenterTo(Self);
  FPasswordEdit := FPasswordField.Edit;
  FPasswordEdit.PasswordChar := #0;
  { Centred, because what goes in here is eight characters read off another
    screen or over the telephone, not prose. }
  FPasswordEdit.Alignment := taCenter;
  FPasswordEdit.OnChange := @PasswordChanged;
  FPasswordEdit.OnKeyDown := @PromptKeyDown;

  { The rule is stated where it is needed rather than discovered by being
    refused. Without it the window accepted anything, closed, and left the
    session waiting for a password that had already been rejected. }
  FHintLabel := TLabel.Create(Self);
  FHintLabel.Parent := Self;
  FHintLabel.Left := 24;
  FHintLabel.Top := 130;
  FHintLabel.Width := ClientWidth - 48;
  FHintLabel.WordWrap := True;

  FConfirmButton := TButton.Create(Self);
  FConfirmButton.Parent := Self;
  FConfirmButton.Caption := StrPasswordPromptConnect;
  FConfirmButton.Width := 130;
  FConfirmButton.Height := 34;
  FConfirmButton.Font.Height := SHELL_BUTTON_FONT_HEIGHT;
  FConfirmButton.Anchors := [akTop];
  FConfirmButton.AnchorParallel(akRight, 0, FPasswordField);
  FConfirmButton.Top := ClientHeight - 24 - FConfirmButton.Height;
  FConfirmButton.Default := True;
  FConfirmButton.Enabled := False;
  FConfirmButton.OnClick := @ConfirmClicked;

  FCancelButton := TButton.Create(Self);
  FCancelButton.Parent := Self;
  FCancelButton.Caption := StrPasswordPromptCancel;
  FCancelButton.Width := 130;
  FCancelButton.Height := 34;
  FCancelButton.Font.Height := SHELL_BUTTON_FONT_HEIGHT;
  FCancelButton.Anchors := [akTop];
  FCancelButton.AnchorToNeighbour(akRight, 12, FConfirmButton);
  FCancelButton.Top := FConfirmButton.Top;
  FCancelButton.Cancel := True;
  FCancelButton.OnClick := @CancelClicked;

  ActiveControl := FPasswordEdit;
  PasswordChanged(nil);
  ApplyTheme(Self);
  FPasswordEdit.Font.Color := THEME_PROMINENT;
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
  ModalResult := mrOk;
end;

procedure TPasswordPromptForm.CancelClicked(ASender: TObject);
begin
  ModalResult := mrCancel;
end;

function AskTemporaryPassword(AOwnerForm: TCustomForm;
  const APeerName, APreviousProblem: string): string;
var
  Prompt: TPasswordPromptForm;
begin
  Result := '';
  Prompt := TPasswordPromptForm.CreateNew(AOwnerForm);
  try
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
