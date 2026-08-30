program RemoteSessionFormTests;

{$mode objfpc}{$H+}

uses
  Interfaces,
  Controls,
  Forms,
  Graphics,
  LCLType,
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
  FramePixels: TBytes;
  ToggleKey: Word;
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
      (RemoteForm.ButtonFullScreen.Caption = 'Full screen (F13)'),
      'Remote session window did not restore its windowed state');
    { A Remote Desktop session sends every present through GDI, so the D3D11
      presenter is switched off there and the picture travels the GUI path
      instead. Once disabled, neither the surface handoff nor the pixel one
      may quietly rebuild it: both create the presenter lazily, and either
      would put the emulated swap chain straight back in the way. Both must
      decline so the caller falls through to SetVideoImage. }
    SetLength(FramePixels, 64 * 64 * 4);
    FillChar(FramePixels[0], Length(FramePixels), $40);
    Check(RemoteForm.SetVideoPixels(FramePixels, 64, 64, 64 * 4, 'test',
      False),
      'The D3D11 presenter refused a valid frame before being disabled, so ' +
      'the check below would pass for the wrong reason');
    RemoteForm.DisableDirectPresentation;
    Check(not RemoteForm.SetVideoPixels(FramePixels, 64, 64, 64 * 4, 'test',
      False),
      'Pixel presentation rebuilt the D3D11 presenter after being disabled');
    Check(not RemoteForm.SetVideoSurface(nil, 2304, 1440, 'test', False),
      'Direct surface presentation was accepted after being disabled');

    { The assistant is often reached over Remote Desktop from a Mac, where
      macOS claims F1-F12 and F11 never arrives. F13 must toggle, F11 must keep
      working for plain Windows keyboards that have no F13, and neither may
      reach the assisted machine as remote input. }
    ToggleKey := VK_F13;
    RemoteForm.FormKeyDown(nil, ToggleKey, []);
    Check(RemoteForm.BorderStyle = bsNone,
      'F13 did not enter full screen');
    Check(ToggleKey = 0,
      'F13 was forwarded to the assisted machine instead of being consumed');
    ToggleKey := VK_F13;
    RemoteForm.FormKeyDown(nil, ToggleKey, []);
    Check(RemoteForm.BorderStyle = bsSizeable,
      'F13 did not leave full screen');
    ToggleKey := VK_F11;
    RemoteForm.FormKeyDown(nil, ToggleKey, []);
    Check(RemoteForm.BorderStyle = bsNone,
      'F11 stopped toggling full screen when F13 was added');
    ToggleKey := VK_F11;
    RemoteForm.FormKeyDown(nil, ToggleKey, []);
    Check(RemoteForm.BorderStyle = bsSizeable,
      'F11 did not leave full screen');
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
