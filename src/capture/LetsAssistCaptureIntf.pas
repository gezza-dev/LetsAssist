unit LetsAssistCaptureIntf;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureActivity,
  SysUtils;

type
  { Optional native capture sizing. The backend serializes updates on its
    capture owner; callers only request limits. False leaves CPU preparation
    available. No platform handle is exposed in the common interface. }
  ICaptureOutputSizeControl = interface
    ['{ED79672C-29EA-4617-A15C-07CAE5E50D63}']
    function SetMaximumDimensions(Width, Height: Cardinal): Boolean;
  end;

  { Removal must synchronize with callbacks already in flight. The callback
    only wakes the capture worker; it must never capture or call a frame sink. }
  TCaptureFrameReady = procedure(Context: Pointer); cdecl;
  ICaptureFrameNotification = interface
    ['{E28850B0-0BCB-45E8-AD65-E13C5A886CF6}']
    function SetFrameNotification(Callback: TCaptureFrameReady;
      Context: Pointer): Boolean;
  end;

  { Optional, nonblocking startup readiness check, polled on the capture thread.
    The worker bounds the wait and remains cancellable before backend Start. }
  ICaptureStartupGate = interface
    ['{975120A6-7716-471D-B615-A77D9648C791}']
    function Ready: Boolean;
  end;

  ICaptureStartupDiagnostics = interface
    ['{08B15E04-04B5-4C30-9370-00B8DDD7CE58}']
    function Description: string;
  end;

  { Platform capture backends may keep a frame in native GPU memory. Consumers
    that cannot accept the surface directly can materialize it on demand. The
    common interface deliberately exposes no Windows or D3D type. }
  ICaptureFrameSurface = interface
    ['{58808E7B-C35C-4EBF-85A5-5DCDCF81C559}']
    function BackendName: string;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;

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
    Activity: TCaptureActivity;
    Width: Cardinal;
    Height: Cardinal;
    Stride: Cardinal;
    PixelFormat: TCapturePixelFormat;
    TimestampMilliseconds: QWord;
    Pixels: TBytes;
    Surface: ICaptureFrameSurface;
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
function CaptureFrameHasStorage(const AFrame: TCaptureFrame): Boolean;
procedure MaterializeCaptureFrame(var AFrame: TCaptureFrame);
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
  AFrame.Surface := nil;
  AFrame.Activity := Default(TCaptureActivity);
end;

function CaptureFrameByteCount(const AFrame: TCaptureFrame): QWord;
begin
  Result := QWord(AFrame.Stride) * QWord(AFrame.Height);
end;

function CaptureFrameHasStorage(const AFrame: TCaptureFrame): Boolean;
begin
  Result := (Length(AFrame.Pixels) > 0) or Assigned(AFrame.Surface);
end;

procedure MaterializeCaptureFrame(var AFrame: TCaptureFrame);
var
  MaterializedStride: Cardinal;
  RequiredBytes: QWord;
begin
  if Length(AFrame.Pixels) > 0 then
    Exit;
  if not Assigned(AFrame.Surface) then
    raise EArgumentException.Create('Capture frame has no pixel or GPU storage');
  MaterializedStride := 0;
  AFrame.Surface.Materialize(AFrame.Pixels, MaterializedStride);
  if MaterializedStride < AFrame.Width * 4 then
    raise EArgumentException.Create('Materialized capture stride is invalid');
  AFrame.Stride := MaterializedStride;
  RequiredBytes := CaptureFrameByteCount(AFrame);
  if (RequiredBytes > High(SizeInt)) or
    (QWord(Length(AFrame.Pixels)) < RequiredBytes) then
    raise EArgumentException.Create('Materialized capture frame is truncated');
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
