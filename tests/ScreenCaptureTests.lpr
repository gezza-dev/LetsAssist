program ScreenCaptureTests;

{$mode objfpc}{$H+}
{$interfaces corba}

uses
  LetsAssistCaptureIntf,
  SysUtils,
  WindowsGdiScreenCapture;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure TestPrimaryMonitorCapture;
var
  Capture: IScreenCapture;
  FirstFrame: TCaptureFrame;
  SecondFrame: TCaptureFrame;
begin
  FirstFrame := Default(TCaptureFrame);
  SecondFrame := Default(TCaptureFrame);
  Capture := TWindowsGdiScreenCapture.Create;
  try
    Check(not Capture.IsActive, 'Capture unexpectedly starts active');
    Capture.Start;
    Check(Capture.IsActive, 'Capture did not start');
    Check(Capture.CaptureFrame(FirstFrame), 'First frame was not captured');
    Check(FirstFrame.Width > 0, 'Captured width is zero');
    Check(FirstFrame.Height > 0, 'Captured height is zero');
    Check(FirstFrame.Stride = FirstFrame.Width * 4,
      'BGRA frame stride is invalid');
    Check(FirstFrame.PixelFormat = cpfBgra32,
      'Captured pixel format is invalid');
    Check(QWord(Length(FirstFrame.Pixels)) =
      CaptureFrameByteCount(FirstFrame), 'Captured byte count is invalid');
    Check(FirstFrame.TimestampMilliseconds > 0,
      'Captured timestamp is invalid');

    Check(Capture.CaptureFrame(SecondFrame), 'Second frame was not captured');
    Check((SecondFrame.Width = FirstFrame.Width) and
      (SecondFrame.Height = FirstFrame.Height),
      'Capture dimensions changed unexpectedly');
    Check(SecondFrame.TimestampMilliseconds >=
      FirstFrame.TimestampMilliseconds, 'Capture timestamp moved backwards');
    Capture.Stop;
    Check(not Capture.IsActive, 'Capture did not stop');
    WriteLn(Format('Primary monitor BGRA capture: OK (%dx%d, %d bytes)',
      [FirstFrame.Width, FirstFrame.Height, Length(FirstFrame.Pixels)]));
    ClearCaptureFrame(SecondFrame);
    Check(Length(SecondFrame.Pixels) = 0,
      'Cleared frame retained its pixel buffer');
  finally
    ClearCaptureFrame(SecondFrame);
    ClearCaptureFrame(FirstFrame);
    Capture := nil;
  end;
end;

begin
  try
    TestPrimaryMonitorCapture;
    WriteLn('LetsAssist Windows screen capture tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
