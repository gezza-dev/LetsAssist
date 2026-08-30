unit PasswordPromptForm;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  Controls,
  Forms,
  Graphics,
  StdCtrls,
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
    FPasswordEdit: TEdit;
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
  const APeerName: string): string;

implementation

uses
  LCLType;

const
  PROMPT_FONT_HEIGHT = -15;
  ENTRY_FONT_HEIGHT = -24;

constructor TPasswordPromptForm.CreateNew(AOwner: TComponent;
  ADummy: Integer);
begin
  inherited CreateNew(AOwner, ADummy);
  BorderStyle := bsDialog;
  Position := poDesigned;
  ClientWidth := 460;
  ClientHeight := 210;
  Caption := 'Password temporanea';

  FPromptLabel := TLabel.Create(Self);
  FPromptLabel.Parent := Self;
  FPromptLabel.Left := 24;
  FPromptLabel.Top := 24;
  FPromptLabel.Width := ClientWidth - 48;
  FPromptLabel.WordWrap := True;
  FPromptLabel.Font.Height := PROMPT_FONT_HEIGHT;

  FPasswordEdit := TEdit.Create(Self);
  FPasswordEdit.Parent := Self;
  FPasswordEdit.Left := 24;
  FPasswordEdit.Top := 76;
  FPasswordEdit.Width := ClientWidth - 48;
  FPasswordEdit.Height := 46;
  FPasswordEdit.Font.Height := ENTRY_FONT_HEIGHT;
  FPasswordEdit.AutoSize := False;
  FPasswordEdit.PasswordChar := #0;
  FPasswordEdit.OnChange := @PasswordChanged;
  FPasswordEdit.OnKeyDown := @PromptKeyDown;

  FConfirmButton := TButton.Create(Self);
  FConfirmButton.Parent := Self;
  FConfirmButton.Caption := 'Connetti';
  FConfirmButton.Width := 130;
  FConfirmButton.Height := 38;
  FConfirmButton.Left := ClientWidth - 24 - FConfirmButton.Width;
  FConfirmButton.Top := ClientHeight - 24 - FConfirmButton.Height;
  FConfirmButton.Default := True;
  FConfirmButton.Enabled := False;
  FConfirmButton.OnClick := @ConfirmClicked;

  FCancelButton := TButton.Create(Self);
  FCancelButton.Parent := Self;
  FCancelButton.Caption := 'Annulla';
  FCancelButton.Width := 130;
  FCancelButton.Height := 38;
  FCancelButton.Left := FConfirmButton.Left - 12 - FCancelButton.Width;
  FCancelButton.Top := FConfirmButton.Top;
  FCancelButton.Cancel := True;
  FCancelButton.OnClick := @CancelClicked;

  ActiveControl := FPasswordEdit;
end;

function TPasswordPromptForm.Password: string;
begin
  Result := FPasswordEdit.Text;
end;

procedure TPasswordPromptForm.PasswordChanged(ASender: TObject);
begin
  { An empty password cannot be sent, so the button says so rather than
    letting a click fail. }
  FConfirmButton.Enabled := Trim(FPasswordEdit.Text) <> '';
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
  const APeerName: string): string;
var
  Prompt: TPasswordPromptForm;
begin
  Result := '';
  Prompt := TPasswordPromptForm.CreateNew(AOwnerForm);
  try
    if APeerName <> '' then
      Prompt.FPromptLabel.Caption :=
        'Inserisci la password temporanea di ' + APeerName + '.'
    else
      Prompt.FPromptLabel.Caption :=
        'Inserisci la password temporanea del computer remoto.';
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
