Unit GuiPasswordEntry;
{$mode objfpc}{$H+}

Interface

Uses Classes,SysUtils,Forms,Controls,PasswordPromptForm;

Type
  TPasswordSubmit = Procedure (Const Password:String) Of object;
  TPasswordEntryNotice = Procedure (Const Detail:String) Of object;
  TPasswordEntryCancel = Procedure  Of object;
  TPasswordEntry = Class
    Private
      FOwner: TCustomForm;
      FValid: TPasswordPromptValid;
      FSubmit: TPasswordSubmit;
      FCancel: TPasswordEntryCancel;
      FNotice: TPasswordEntryNotice;
      FModal,FProcessing,FAborted: Boolean;
      Procedure PromptClosed(Sender:TObject;Var Action:TCloseAction);
      Function Valid: Boolean;
      Procedure Consume(ResultCode:Integer;Const Value:String);
    Public
      Prompt: TPasswordPromptForm;
      constructor Create(Owner:TCustomForm;Modal:Boolean;StillValid:TPasswordPromptValid;
                         Submit:TPasswordSubmit;Cancel:TPasswordEntryCancel;Notice:
                         TPasswordEntryNotice);
      destructor Destroy;
      override;
      Procedure RequestWithAdmitted(Var Password:String);
      Procedure Request(Const Problem:String='');
      Procedure Poll;
      Procedure Close;
  End;

Implementation

Uses LetsAssistCrypto,LetsAssistStrings,LetsAssistTheme;
constructor TPasswordEntry.Create(Owner:TCustomForm;Modal:Boolean;StillValid:TPasswordPromptValid;
                                  Submit:TPasswordSubmit;Cancel:TPasswordEntryCancel;Notice:
                                  TPasswordEntryNotice);
Begin
  inherited Create;
  FOwner := Owner;
  FModal := Modal;
  FValid := StillValid;
  FSubmit := Submit;
  FCancel := Cancel;
  FNotice := Notice;
End;
destructor TPasswordEntry.Destroy;
Begin
  FreeAndNil(Prompt);
  inherited Destroy;
End;
Function TPasswordEntry.Valid: Boolean;
Begin
  Result := Not FAborted And (Not Assigned(FValid) Or FValid());
End;
Procedure TPasswordEntry.PromptClosed(Sender:TObject;Var Action:TCloseAction);
Begin
  Action := caHide;
  If FModal And (Prompt.ModalResult=mrOK) Then Exit;
  Prompt.FPasswordEdit.Clear;
  Prompt.ModalResult := mrCancel;
End;
Procedure TPasswordEntry.Close;
Begin
  FAborted := True;
  If Not Assigned(Prompt) Then Exit;
  Prompt.FPasswordEdit.Clear;
  If FProcessing Then Prompt.ModalResult := mrCancel
  Else FreeAndNil(Prompt);
End;
Procedure TPasswordEntry.Consume(ResultCode:Integer;Const Value:String);

Var Password: string;
  Problem: string;
Begin
  If Not Valid Then
    Begin
      If Assigned(FNotice) Then FNotice(
                   StrPasswordEntryExpired
        );
      Exit;
    End;
  If ResultCode<>mrOK Then
    Begin
      If Assigned(FCancel) Then FCancel;
      Exit;
    End;
  Password := '';
  Problem := '';
  Try
    Try
      Password := NormalizeTemporaryPassword(Value);
      FSubmit(Password);
    Except
      on E: Exception Do
            Begin
              If Not Valid Then Exit;
              Problem := E.Message;
              If Assigned(FNotice) Then FNotice(Format(StrPasswordRefusedWithReason,[Problem]));
            End;
End;
Finally
  SecureClearString(Password);
End;
If Problem<>'' Then Request(Problem);
End;
Procedure TPasswordEntry.Request(Const Problem:String);

Var Value: string;
  Code: Integer;
Begin
  If FProcessing Then Exit;
  FAborted := False;
  If Not Valid Then Exit;
  If Assigned(Prompt) Then
    Begin
      Prompt.BringToFront;
      Exit;
    End;
  Prompt := TPasswordPromptForm.Create(FOwner);
  ApplyTheme(Prompt);
  Prompt.StillValid := @Valid;
  Prompt.ValidityTimer.Enabled := True;
  Prompt.OnClose := @PromptClosed;
  Prompt.FHintLabel.Caption := Problem;
  If Assigned(FOwner) Then
    Begin
      Prompt.Left := FOwner.Left+(FOwner.Width-Prompt.Width) Div 2;
      Prompt.Top := FOwner.Top+(FOwner.Height-Prompt.Height) Div 2;
    End;
  If Not FModal Then
    Begin
      Prompt.Show;
      Exit;
    End;
  FProcessing := True;
  Value := '';
  Try
    Code := Prompt.ShowModal;
    If Code=mrOK Then Value := Prompt.Password;
  Finally
    FreeAndNil(Prompt);
    FProcessing := False;
End;
Try
  Consume(Code,Value);
Finally
  SecureClearString(Value);
End;
End;
Procedure TPasswordEntry.RequestWithAdmitted(Var Password:String);
Begin
  FAborted := False;
  Try
    If (Password<>'') And Valid Then
      Try
        FSubmit(Password);
        Exit;
      Except
        on E: Exception Do
              If Assigned(FNotice) Then FNotice(Format(StrPasswordRefusedWithReason,[E.Message]));
End;
Finally
  SecureClearString(Password);
End;
Request;
End;
Procedure TPasswordEntry.Poll;

Var Value: string;
  Code: Integer;
Begin
  If FProcessing Or Not Assigned(Prompt) Then Exit;
  If Not Valid Then
    Begin
      Close;
      Exit;
    End;
  Code := Prompt.ModalResult;
  If Code=mrNone Then Exit;
  Value := '';
  Try
    If Code=mrOK Then Value := Prompt.Password;
    FreeAndNil(Prompt);
    Consume(Code,Value);
  Finally
    SecureClearString(Value);
End;
End;
End.
