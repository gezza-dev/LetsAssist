unit GuiDiagnosticSharing;
{$mode objfpc}{$H+}
interface
uses Classes, StdCtrls, LetsAssistSession;
type
 TDiagnosticSharingControls=class
 private
  FCheck:TCheckBox;FLabel:TLabel;FSession:TSessionController;FPath:string;
  procedure Changed(Sender:TObject);
  procedure LabelClicked(Sender:TObject);
 public
  constructor Create(Check:TCheckBox;LabelControl:TLabel;Session:TSessionController;const Path:string);
  destructor Destroy;override;
 end;
implementation
uses SysUtils, Dialogs, LetsAssistDiagnosticSettings, LetsAssistStrings;
constructor TDiagnosticSharingControls.Create(Check:TCheckBox;LabelControl:TLabel;
 Session:TSessionController;const Path:string);
begin
 inherited Create;FCheck:=Check;FLabel:=LabelControl;FSession:=Session;FPath:=Path;
 try FCheck.Checked:=LoadDiagnosticSharing(FPath);except FCheck.Checked:=False;end;
 if Assigned(FSession) then FSession.DiagnosticLogSharingEnabled:=FCheck.Checked;
 FCheck.OnChange:=@Changed;FLabel.OnClick:=@LabelClicked;
end;
destructor TDiagnosticSharingControls.Destroy;
begin FCheck.OnChange:=nil;FLabel.OnClick:=nil;inherited Destroy;end;
procedure TDiagnosticSharingControls.LabelClicked(Sender:TObject);
begin if FCheck.Enabled then FCheck.Checked:=not FCheck.Checked;end;
procedure TDiagnosticSharingControls.Changed(Sender:TObject);
begin
 try
  SaveDiagnosticSharing(FPath,FCheck.Checked);
  if Assigned(FSession) then FSession.DiagnosticLogSharingEnabled:=FCheck.Checked;
 except on E:Exception do begin
  FCheck.OnChange:=nil;FCheck.Checked:=not FCheck.Checked;FCheck.OnChange:=@Changed;
  MessageDlg(StrDiagnosticPreferencesFailed+E.Message,mtError,[mbOK],0);
 end;end;
end;
end.
