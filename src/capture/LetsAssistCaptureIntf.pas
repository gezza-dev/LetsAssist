unit LetsAssistCaptureIntf;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  SysUtils;

type
  TCapturePixelFormat = (
    cpfBgra32
  );

  TCaptureFrame = record
    Width: Cardinal;
    Height: Cardinal;
    Stride: Cardinal;
    PixelFormat: TCapturePixelFormat;
    TimestampMilliseconds: QWord;
    Pixels: TBytes;
  end;

  IScreenCapture = interface
    ['{C7F20419-1DD0-44A8-9B72-B71C78EEA4DA}']
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

procedure ClearCaptureFrame(var AFrame: TCaptureFrame);
function CaptureFrameByteCount(const AFrame: TCaptureFrame): QWord;

implementation

procedure ClearCaptureFrame(var AFrame: TCaptureFrame);
begin
  if Length(AFrame.Pixels) > 0 then
    FillChar(AFrame.Pixels[0], Length(AFrame.Pixels), 0);
  AFrame.Width := 0;
  AFrame.Height := 0;
  AFrame.Stride := 0;
  AFrame.PixelFormat := cpfBgra32;
  AFrame.TimestampMilliseconds := 0;
  AFrame.Pixels := nil;
end;

function CaptureFrameByteCount(const AFrame: TCaptureFrame): QWord;
begin
  Result := QWord(AFrame.Stride) * QWord(AFrame.Height);
end;

end.
