unit WindowsCursorState;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCursorProtocol,
  SysUtils,
  Windows;

function ReadWindowsCursorState(out AState: TRemoteCursorState): Boolean;
function WindowsCursorHandle(AShape: TRemoteCursorShape): HCURSOR;
function WindowsCursorHotspot(ACursor: HCURSOR; out AX, AY: Integer): Boolean;

type
  IWindowsCursorVisibilityApi = interface
    ['{269C1757-702C-4A05-90CA-36D8295CD59C}']
    function IsCursorVisible: Boolean;
    function SetCursorVisible(AVisible: Boolean): Integer;
  end;

  TWindowsCursorVisibilityLease = class
  private
    FActive: Boolean;
    FAdjustments: Cardinal;
    FApi: IWindowsCursorVisibilityApi;
  public
    constructor Create(const AApi: IWindowsCursorVisibilityApi);
    destructor Destroy; override;
    function Acquire: Boolean;
    procedure Release;
    property Active: Boolean read FActive;
    property Adjustments: Cardinal read FAdjustments;
  end;

function CreateWindowsCursorVisibilityApi: IWindowsCursorVisibilityApi;

implementation

const
  CURSOR_ID_ARROW = 32512;
  CURSOR_ID_IBEAM = 32513;
  CURSOR_ID_WAIT = 32514;
  CURSOR_ID_CROSS = 32515;
  CURSOR_ID_UP = 32516;
  CURSOR_ID_SIZENWSE = 32642;
  CURSOR_ID_SIZENESW = 32643;
  CURSOR_ID_SIZEWE = 32644;
  CURSOR_ID_SIZENS = 32645;
  CURSOR_ID_SIZEALL = 32646;
  CURSOR_ID_NO = 32648;
  CURSOR_ID_HAND = 32649;
  CURSOR_ID_APPSTARTING = 32650;
  CURSOR_SHOWING_FLAG = 1;
  MAXIMUM_CURSOR_VISIBILITY_ADJUSTMENTS = 32;

type
  TWindowsCursorVisibilityApi = class(TInterfacedObject,
    IWindowsCursorVisibilityApi)
  public
    function IsCursorVisible: Boolean;
    function SetCursorVisible(AVisible: Boolean): Integer;
  end;

function TWindowsCursorVisibilityApi.IsCursorVisible: Boolean;
var
  CursorInfo: TCursorInfo;
begin
  CursorInfo := Default(TCursorInfo);
  CursorInfo.cbSize := SizeOf(CursorInfo);
  Result := GetCursorInfo(CursorInfo) and
    ((CursorInfo.flags and CURSOR_SHOWING_FLAG) <> 0);
end;

function TWindowsCursorVisibilityApi.SetCursorVisible(
  AVisible: Boolean): Integer;
begin
  Result := ShowCursor(AVisible);
end;

function CreateWindowsCursorVisibilityApi: IWindowsCursorVisibilityApi;
begin
  Result := TWindowsCursorVisibilityApi.Create;
end;

constructor TWindowsCursorVisibilityLease.Create(
  const AApi: IWindowsCursorVisibilityApi);
begin
  inherited Create;
  if not Assigned(AApi) then
    raise EArgumentNilException.Create('Windows cursor visibility API is required');
  FApi := AApi;
end;

destructor TWindowsCursorVisibilityLease.Destroy;
begin
  Release;
  FApi := nil;
  inherited Destroy;
end;

function TWindowsCursorVisibilityLease.Acquire: Boolean;
var
  DisplayCount: Integer;
begin
  if FActive then
    Exit(FApi.IsCursorVisible);
  FActive := True;
  if FApi.IsCursorVisible then
    Exit(True);
  repeat
    DisplayCount := FApi.SetCursorVisible(True);
    Inc(FAdjustments);
  until (DisplayCount >= 0) or
    (FAdjustments >= MAXIMUM_CURSOR_VISIBILITY_ADJUSTMENTS);
  Result := FApi.IsCursorVisible;
end;

procedure TWindowsCursorVisibilityLease.Release;
begin
  if not FActive then
    Exit;
  while FAdjustments > 0 do
  begin
    FApi.SetCursorVisible(False);
    Dec(FAdjustments);
  end;
  FActive := False;
end;

function LoadSystemCursor(AIdentifier: PtrUInt): HCURSOR;
begin
  Result := LoadCursor(0, PChar(AIdentifier));
end;

function WindowsCursorHandle(AShape: TRemoteCursorShape): HCURSOR;
var
  Identifier: PtrUInt;
begin
  case AShape of
    rcsIBeam: Identifier := CURSOR_ID_IBEAM;
    rcsWait: Identifier := CURSOR_ID_WAIT;
    rcsCross: Identifier := CURSOR_ID_CROSS;
    rcsUpArrow: Identifier := CURSOR_ID_UP;
    rcsSizeNWSE: Identifier := CURSOR_ID_SIZENWSE;
    rcsSizeNESW: Identifier := CURSOR_ID_SIZENESW;
    rcsSizeWE: Identifier := CURSOR_ID_SIZEWE;
    rcsSizeNS: Identifier := CURSOR_ID_SIZENS;
    rcsSizeAll: Identifier := CURSOR_ID_SIZEALL;
    rcsNo: Identifier := CURSOR_ID_NO;
    rcsHand: Identifier := CURSOR_ID_HAND;
    rcsAppStarting: Identifier := CURSOR_ID_APPSTARTING;
  else
    Identifier := CURSOR_ID_ARROW;
  end;
  Result := LoadSystemCursor(Identifier);
end;

function DetectCursorShape(ACursor: HCURSOR): TRemoteCursorShape;
var
  Shape: TRemoteCursorShape;
begin
  for Shape := Low(TRemoteCursorShape) to High(TRemoteCursorShape) do
    if ACursor = WindowsCursorHandle(Shape) then
      Exit(Shape);
  Result := rcsArrow;
end;

function ReadWindowsCursorState(out AState: TRemoteCursorState): Boolean;
var
  CursorInfo: TCursorInfo;
  Height: Integer;
  Width: Integer;
begin
  AState := Default(TRemoteCursorState);
  CursorInfo := Default(TCursorInfo);
  CursorInfo.cbSize := SizeOf(CursorInfo);
  Result := GetCursorInfo(CursorInfo);
  if not Result then
    Exit;
  Width := GetSystemMetrics(SM_CXSCREEN);
  Height := GetSystemMetrics(SM_CYSCREEN);
  AState.Visible := ((CursorInfo.flags and CURSOR_SHOWING_FLAG) <> 0) and
    (CursorInfo.ptScreenPos.X >= 0) and (CursorInfo.ptScreenPos.X < Width) and
    (CursorInfo.ptScreenPos.Y >= 0) and (CursorInfo.ptScreenPos.Y < Height);
  if (Width > 1) and (Height > 1) then
  begin
    AState.NormalizedX := Word(MulDiv(CursorInfo.ptScreenPos.X,
      High(Word), Width - 1));
    AState.NormalizedY := Word(MulDiv(CursorInfo.ptScreenPos.Y,
      High(Word), Height - 1));
  end;
  AState.Shape := DetectCursorShape(CursorInfo.hCursor);
end;

function WindowsCursorHotspot(ACursor: HCURSOR; out AX, AY: Integer): Boolean;
var
  IconInfo: TIconInfo;
begin
  AX := 0;
  AY := 0;
  IconInfo := Default(TIconInfo);
  Result := (ACursor <> 0) and GetIconInfo(ACursor, IconInfo);
  if not Result then
    Exit;
  try
    AX := IconInfo.xHotspot;
    AY := IconInfo.yHotspot;
  finally
    if IconInfo.hbmMask <> 0 then
      DeleteObject(IconInfo.hbmMask);
    if IconInfo.hbmColor <> 0 then
      DeleteObject(IconInfo.hbmColor);
  end;
end;

end.
