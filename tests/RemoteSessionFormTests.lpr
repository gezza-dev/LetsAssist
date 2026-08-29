program RemoteSessionFormTests;

{$mode objfpc}{$H+}

uses
  Interfaces,
  Controls,
  Forms,
  Graphics,
  LetsAssistCursorProtocol,
  RemoteSessionForm,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure Run;
var
  Bitmap: TBitmap;
  CursorState: TRemoteCursorState;
  RemoteForm: TRemoteSessionForm;
begin
  Application.Initialize;
  Bitmap := TBitmap.Create;
  RemoteForm := TRemoteSessionForm.Create(nil);
  try
    Check(not RemoteForm.Visible,
      'Remote session window was visible before receiving video');
    Bitmap.SetSize(1280, 720);
    RemoteForm.SetVideoPicture(Bitmap, 'Remote session test', False);
    Check((RemoteForm.ImageRemoteVideo.Picture.Width = 1280) and
      (RemoteForm.ImageRemoteVideo.Picture.Height = 720),
      'Remote session window did not retain the video dimensions');
    Check((RemoteForm.ImageRemoteVideo.AntialiasingMode = amOn) and
      RemoteForm.ImageRemoteVideo.Center and
      RemoteForm.ImageRemoteVideo.Proportional and
      RemoteForm.ImageRemoteVideo.Stretch,
      'Remote session window did not preserve high-quality proportional presentation');
    Check(RemoteForm.LabelSessionState.Caption = 'Remote session test',
      'Remote session window did not apply its status');
    CursorState := Default(TRemoteCursorState);
    CursorState.Visible := True;
    CursorState.Shape := rcsArrow;
    CursorState.Width := 32;
    CursorState.Height := 32;
    RemoteForm.SetRemoteCursorState(CursorState);
    RemoteForm.SetControlState(True, False, False);
    Check(RemoteForm.ButtonStopControl.Enabled and
      (RemoteForm.ButtonStopControl.Caption = 'Request control'),
      'Remote session request-control action was not enabled');
    RemoteForm.SetControlState(False, True, False);
    Check(not RemoteForm.ButtonStopControl.Enabled and
      (RemoteForm.ButtonStopControl.Caption = 'Control pending'),
      'Remote session pending-control state was not shown');
    RemoteForm.SetControlState(False, False, True);
    Check(RemoteForm.ButtonStopControl.Enabled and
      (RemoteForm.ButtonStopControl.Caption = 'Stop control'),
      'Remote session stop-control action was not enabled');
    RemoteForm.ActivateLocalCursorPresentation;
    Check(RemoteForm.ImageRemoteVideo.Cursor = crArrow,
      'Native local cursor presentation did not expose the remote arrow');
    CursorState.NormalizedX := 1024;
    CursorState.NormalizedY := 2048;
    CursorState.Shape := rcsHand;
    RemoteForm.SetRemoteCursorState(CursorState);
    RemoteForm.ActivateLocalCursorPresentation;
    Check(RemoteForm.ImageRemoteVideo.Cursor = crHandPoint,
      'Native local cursor presentation did not follow the remote shape');
    RemoteForm.ClearLocalCursorPresentation;
    RemoteForm.ButtonFullScreen.Click;
    Check((RemoteForm.BorderStyle = bsNone) and
      (RemoteForm.ButtonFullScreen.Caption = 'Exit full screen'),
      'Remote session window did not enter full screen');
    RemoteForm.ButtonFullScreen.Click;
    Check((RemoteForm.BorderStyle = bsSizeable) and
      (RemoteForm.ButtonFullScreen.Caption = 'Full screen (F11)'),
      'Remote session window did not restore its windowed state');
    RemoteForm.ClearVideo(True);
    Check((RemoteForm.ImageRemoteVideo.Picture.Width = 0) and
      not RemoteForm.ButtonStopControl.Enabled and not RemoteForm.Visible,
      'Remote session window did not clear and hide safely');
  finally
    RemoteForm.Free;
    Bitmap.Free;
  end;
  WriteLn('LetsAssist dedicated remote session window tests: OK');
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
