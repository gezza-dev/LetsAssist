unit WindowsGdiScreenCapture;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  SysUtils,
  Windows;

type
  EWindowsScreenCapture = class(Exception);

  TWindowsGdiScreenCapture = class(TInterfacedObject, IScreenCapture)
  private
    FActive: Boolean;
    FBitmap: HBITMAP;
    FBits: Pointer;
    FHeight: Integer;
    FRegion: TCaptureRegion;
    FMemoryDC: HDC;
    FPreviousObject: HGDIOBJ;
    FScreenDC: HDC;
    FWidth: Integer;
    procedure DestroySurface;
    procedure EnsureSurface;
  public
    constructor Create; overload;
    constructor Create(const ARegion: TCaptureRegion); overload;
    destructor Destroy; override;
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

implementation

const
  CAPTUREBLT_ROP = DWORD($40000000);

constructor TWindowsGdiScreenCapture.Create;
begin
  Create(CreateCaptureRegion(0, 0, GetSystemMetrics(SM_CXSCREEN),
    GetSystemMetrics(SM_CYSCREEN)));
end;

constructor TWindowsGdiScreenCapture.Create(const ARegion: TCaptureRegion);
begin
  inherited Create;
  ValidateCaptureRegion(ARegion);
  FRegion := ARegion;
end;

function TWindowsGdiScreenCapture.BackendName: string;
begin
  Result := 'Windows GDI fallback';
end;

procedure TWindowsGdiScreenCapture.DestroySurface;
begin
  if (FMemoryDC <> 0) and (FPreviousObject <> 0) then
    SelectObject(FMemoryDC, FPreviousObject);
  FPreviousObject := 0;
  if FBitmap <> 0 then
    DeleteObject(FBitmap);
  FBitmap := 0;
  FBits := nil;
  if FMemoryDC <> 0 then
    DeleteDC(FMemoryDC);
  FMemoryDC := 0;
  if FScreenDC <> 0 then
    ReleaseDC(0, FScreenDC);
  FScreenDC := 0;
  FWidth := 0;
  FHeight := 0;
end;

procedure TWindowsGdiScreenCapture.EnsureSurface;
var
  BitmapInfo: TBitmapInfo;
  CurrentHeight: Integer;
  CurrentWidth: Integer;
begin
  CurrentWidth := FRegion.Width;
  CurrentHeight := FRegion.Height;
  if (CurrentWidth <= 0) or (CurrentHeight <= 0) then
    raise EWindowsScreenCapture.Create('Selected monitor dimensions are unavailable');
  if (FBitmap <> 0) and (CurrentWidth = FWidth) and
    (CurrentHeight = FHeight) then
    Exit;

  DestroySurface;
  FScreenDC := GetDC(0);
  if FScreenDC = 0 then
    raise EWindowsScreenCapture.Create('Unable to acquire the desktop device context');
  FMemoryDC := CreateCompatibleDC(FScreenDC);
  if FMemoryDC = 0 then
  begin
    DestroySurface;
    raise EWindowsScreenCapture.Create('Unable to create a capture device context');
  end;

  BitmapInfo := Default(TBitmapInfo);
  BitmapInfo.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
  BitmapInfo.bmiHeader.biWidth := CurrentWidth;
  BitmapInfo.bmiHeader.biHeight := -CurrentHeight;
  BitmapInfo.bmiHeader.biPlanes := 1;
  BitmapInfo.bmiHeader.biBitCount := 32;
  BitmapInfo.bmiHeader.biCompression := BI_RGB;
  FBitmap := CreateDIBSection(FScreenDC, BitmapInfo, DIB_RGB_COLORS,
    FBits, 0, 0);
  if (FBitmap = 0) or not Assigned(FBits) then
  begin
    DestroySurface;
    raise EWindowsScreenCapture.Create('Unable to allocate the capture surface');
  end;
  FPreviousObject := SelectObject(FMemoryDC, FBitmap);
  if (FPreviousObject = 0) or (FPreviousObject = HGDIOBJ(-1)) then
  begin
    FPreviousObject := 0;
    DestroySurface;
    raise EWindowsScreenCapture.Create('Unable to select the capture surface');
  end;
  FWidth := CurrentWidth;
  FHeight := CurrentHeight;
end;

destructor TWindowsGdiScreenCapture.Destroy;
begin
  Stop;
  inherited Destroy;
end;

procedure TWindowsGdiScreenCapture.Start;
begin
  EnsureSurface;
  FActive := True;
end;

procedure TWindowsGdiScreenCapture.Stop;
begin
  FActive := False;
  DestroySurface;
end;

function TWindowsGdiScreenCapture.IsActive: Boolean;
begin
  Result := FActive;
end;

function TWindowsGdiScreenCapture.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
var
  ByteCount: QWord;
begin
  AFrame := Default(TCaptureFrame);
  ClearCaptureFrame(AFrame);
  if not FActive then
    raise EWindowsScreenCapture.Create('Screen capture is not active');
  EnsureSurface;
  if not BitBlt(FMemoryDC, 0, 0, FWidth, FHeight, FScreenDC,
    FRegion.Left, FRegion.Top,
    SRCCOPY or CAPTUREBLT_ROP) then
    raise EWindowsScreenCapture.Create('Desktop capture failed');

  AFrame.Width := FWidth;
  AFrame.Height := FHeight;
  AFrame.Stride := FWidth * 4;
  AFrame.PixelFormat := cpfBgra32;
  AFrame.TimestampMilliseconds := GetTickCount64;
  ByteCount := CaptureFrameByteCount(AFrame);
  if ByteCount > High(SizeInt) then
    raise EWindowsScreenCapture.Create('Captured frame is too large');
  SetLength(AFrame.Pixels, SizeInt(ByteCount));
  if ByteCount > 0 then
    Move(FBits^, AFrame.Pixels[0], SizeInt(ByteCount));
  Result := True;
end;

end.
