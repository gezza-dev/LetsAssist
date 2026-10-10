unit WindowsDisplayModes;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses Types, LetsAssistDisplayModes, LetsAssistCaptureIntf;
function CreateWindowsDisplayModeControl(const Region: TCaptureRegion): IDisplayModeControl;
function WindowsDesktopLayout(const Bounds, Work: Types.TRect): TDesktopLayout;
implementation
uses Windows, SysUtils, Math;
type
  TMonitorInfoExW = record
    Size: DWORD;
    Monitor, Work: TRect;
    Flags: DWORD;
    Device: array[0..31] of WideChar;
  end;
function DisplayMonitorFromRect(Rect: PRect; Flags: DWORD): THandle; stdcall;
  external 'user32' name 'MonitorFromRect';
function DisplayMonitorInfo(Monitor:THandle; var Info:TMonitorInfoExW):BOOL;stdcall;
  external 'user32' name 'GetMonitorInfoW';
function DisplaySettings(Device:PWideChar;Index:DWORD;var Mode:DEVMODEW;Flags:DWORD):BOOL;stdcall;
  external 'user32' name 'EnumDisplaySettingsExW';
function ChangeSettings(Device:PWideChar;Mode:LPDEVMODEW;Window:HWND;Flags:DWORD;Reserved:Pointer):LONG;stdcall;
  external 'user32' name 'ChangeDisplaySettingsExW';
type
  TWindowsDisplayModeControl = class(TInterfacedObject, IDisplayModeControl, IDisplayLayoutControl)
  private
    FDevice: UnicodeString;
    FOriginal, FLastApplied: DEVMODEW;
    FChanged: Boolean;
    function ReadMode(Index: DWORD;out Mode: DEVMODEW): Boolean;
  public
    constructor Create(const Region: TCaptureRegion);
    destructor Destroy; override;
    function Modes(out Current: Cardinal): TDisplayModes;
    procedure Apply(NativeId: Cardinal);
    procedure Restore;
    function CaptureRegion: TCaptureRegion;
    function DesktopLayout: TDesktopLayout;
  end;
function SameMode(const A,B:DEVMODEW):Boolean;
begin
 Result:=(A.dmPelsWidth=B.dmPelsWidth) and (A.dmPelsHeight=B.dmPelsHeight) and
   (A.dmBitsPerPel=B.dmBitsPerPel) and (A.dmDisplayFrequency=B.dmDisplayFrequency) and
   (A.dmDisplayOrientation=B.dmDisplayOrientation);
end;
constructor TWindowsDisplayModeControl.Create(const Region:TCaptureRegion);
var Rect:TRect;Info:TMonitorInfoExW;Monitor:THandle;
begin
  inherited Create;
  Rect.Left:=Region.Left;Rect.Top:=Region.Top;
  Rect.Right:=Rect.Left+Integer(Region.Width);Rect.Bottom:=Rect.Top+Integer(Region.Height);
  Monitor:=DisplayMonitorFromRect(@Rect,0);Info:=Default(TMonitorInfoExW);Info.Size:=SizeOf(Info);
  if (Monitor=0) or not DisplayMonitorInfo(Monitor,Info) then
    raise Exception.Create('Capture display is no longer attached');
  if (Info.Monitor.Left<>Rect.Left) or (Info.Monitor.Top<>Rect.Top) or
    (Info.Monitor.Right<>Rect.Right) or (Info.Monitor.Bottom<>Rect.Bottom) then
    raise Exception.Create('Capture display geometry has changed');
  FDevice:=PWideChar(@Info.Device[0]);
end;
destructor TWindowsDisplayModeControl.Destroy;
begin try Restore;except end;inherited Destroy;end;
function TWindowsDisplayModeControl.ReadMode(Index:DWORD;out Mode:DEVMODEW):Boolean;
begin Mode:=Default(DEVMODEW);Mode.dmSize:=SizeOf(Mode);Result:=DisplaySettings(PWideChar(FDevice),Index,Mode,0);end;
function TWindowsDisplayModeControl.Modes(out Current:Cardinal):TDisplayModes;
var NowMode,M:DEVMODEW;D:TDisplayMode;I:Cardinal;
begin
  Result:=nil;Current:=High(Cardinal);
  if not ReadMode(ENUM_CURRENT_SETTINGS,NowMode) then raise Exception.Create('Cannot read current display mode');
  { Find the exact current mode before deduplicating refresh rates. }
  I:=0;
  while (I<4096) and ReadMode(I,M) do begin
    if SameMode(M,NowMode) then begin Current:=I;Break;end;
    Inc(I);
  end;
  if Current<>High(Cardinal) then begin
    D:=Default(TDisplayMode);D.NativeId:=Current;
    D.Width:=NowMode.dmPelsWidth;D.Height:=NowMode.dmPelsHeight;
    D.PixelWidth:=D.Width;D.PixelHeight:=D.Height;D.RefreshRate:=NowMode.dmDisplayFrequency;
    AddDisplayMode(Result,D,Current);
  end;
  I:=0;
  while (I<4096) and ReadMode(I,M) do begin
    if (M.dmBitsPerPel=NowMode.dmBitsPerPel) and (M.dmBitsPerPel>=32) and
      (M.dmDisplayOrientation=NowMode.dmDisplayOrientation) and
      ((M.dmDisplayFlags and DM_INTERLACED)=0) then begin
      D:=Default(TDisplayMode);D.NativeId:=I;D.Width:=M.dmPelsWidth;D.Height:=M.dmPelsHeight;
      D.PixelWidth:=D.Width;D.PixelHeight:=D.Height;D.RefreshRate:=M.dmDisplayFrequency;
      AddDisplayMode(Result,D,Current);
    end;
    Inc(I);
  end;
end;
procedure TWindowsDisplayModeControl.Apply(NativeId:Cardinal);
var M,NowMode:DEVMODEW;Code:LONG;
begin
  if not ReadMode(ENUM_CURRENT_SETTINGS,NowMode) or not ReadMode(NativeId,M) then
    raise Exception.Create('Requested display mode is no longer available');
  if (M.dmBitsPerPel<>NowMode.dmBitsPerPel) or (M.dmDisplayOrientation<>NowMode.dmDisplayOrientation) then
    raise Exception.Create('Requested display mode is incompatible');
  Code:=ChangeSettings(PWideChar(FDevice),@M,0,CDS_TEST,nil);
  if Code<>DISP_CHANGE_SUCCESSFUL then raise Exception.CreateFmt('Display mode rejected (%d)',[Code]);
  Code:=ChangeSettings(PWideChar(FDevice),@M,0,0,nil); { Session-only; no registry write. }
  if Code<>DISP_CHANGE_SUCCESSFUL then raise Exception.CreateFmt('Display mode change failed (%d)',[Code]);
  if not FChanged then FOriginal:=NowMode;
  if not ReadMode(ENUM_CURRENT_SETTINGS,FLastApplied) then FLastApplied:=M;
  FChanged:=True;
end;
procedure TWindowsDisplayModeControl.Restore;
var M:DEVMODEW;Code:LONG;
begin
  if not FChanged then Exit;
  if not ReadMode(ENUM_CURRENT_SETTINGS,M) then raise Exception.Create('Cannot restore a detached display');
  if SameMode(M,FLastApplied) then begin
    Code:=ChangeSettings(PWideChar(FDevice),@FOriginal,0,0,nil);
    if Code<>DISP_CHANGE_SUCCESSFUL then raise Exception.CreateFmt('Display restore failed (%d)',[Code]);
  end;
  FChanged:=False;
end;
function TWindowsDisplayModeControl.CaptureRegion:TCaptureRegion;
var M:DEVMODEW;
begin
  if not ReadMode(ENUM_CURRENT_SETTINGS,M) then raise Exception.Create('Capture display is no longer attached');
  Result:=CreateCaptureRegion(M.dmPosition.x,M.dmPosition.y,M.dmPelsWidth,M.dmPelsHeight);
end;
function CreateWindowsDisplayModeControl(const Region:TCaptureRegion):IDisplayModeControl;
begin Result:=TWindowsDisplayModeControl.Create(Region);end;
function WindowsDesktopLayout(const Bounds, Work: Types.TRect): TDesktopLayout;
begin
  Result:=Default(TDesktopLayout);
  if Bounds.Height<=0 then Exit;
  Result.Height:=Bounds.Height;
  { Only a reserved band at the TOP moves the overlay. Bottom/side taskbars
    leave TopInset at zero. These coordinates belong to the captured monitor. }
  if Work.Top>Bounds.Top then
    Result.TopInset:=Min(Work.Top-Bounds.Top,Bounds.Height div 4);
end;
function TWindowsDisplayModeControl.DesktopLayout: TDesktopLayout;
var Region:TCaptureRegion;R:TRect;Info:TMonitorInfoExW;Monitor:THandle;
begin
  Region:=CaptureRegion;
  R:=Types.Rect(Region.Left,Region.Top,Region.Left+Integer(Region.Width),Region.Top+Integer(Region.Height));
  Monitor:=DisplayMonitorFromRect(@R,0);
  Info:=Default(TMonitorInfoExW);Info.Size:=SizeOf(Info);
  if (Monitor=0) or not DisplayMonitorInfo(Monitor,Info) then
    raise Exception.Create('Cannot read captured display work area');
  Result:=WindowsDesktopLayout(Info.Monitor,Info.Work);
end;
end.
