unit LetsAssistCaptureIntf;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  SysUtils;

type
  TCaptureRegion = record
    Left: Integer;
    Top: Integer;
    Width: Cardinal;
    Height: Cardinal;
  end;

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
function CreateCaptureRegion(ALeft, ATop: Integer; AWidth,
  AHeight: Cardinal): TCaptureRegion;
procedure ValidateCaptureRegion(const ARegion: TCaptureRegion);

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

function CreateCaptureRegion(ALeft, ATop: Integer; AWidth,
  AHeight: Cardinal): TCaptureRegion;
begin
  Result.Left := ALeft;
  Result.Top := ATop;
  Result.Width := AWidth;
  Result.Height := AHeight;
  ValidateCaptureRegion(Result);
end;

procedure ValidateCaptureRegion(const ARegion: TCaptureRegion);
begin
  if (ARegion.Width = 0) or (ARegion.Height = 0) then
    raise EArgumentOutOfRangeException.Create(
      'Capture region dimensions must be positive');
  if (Int64(ARegion.Left) + ARegion.Width > High(Integer)) or
    (Int64(ARegion.Top) + ARegion.Height > High(Integer)) then
    raise EArgumentOutOfRangeException.Create('Capture region is out of range');
end;

end.
