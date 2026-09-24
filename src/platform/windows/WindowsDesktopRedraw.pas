unit WindowsDesktopRedraw;
{$mode objfpc}{$H+}
interface
uses Windows, LetsAssistCaptureIntf;
{ Invalidate on the UI thread, then poll on the capture thread. No synchronous
  cross-process paints: an unresponsive application must not hang LetsAssist. }
function RequestWindowsDesktopRedraw: ICaptureStartupGate;
{ Pointer-free list-view messages only. Deadline bounds the two cross-process
  sends; the caller must first identify the desktop's Explorer icon list. }
function RedrawListViewItems(Wnd:HWND; Deadline:QWord; out Count:Cardinal):Boolean;
implementation
uses SysUtils;
const LV_GETITEMCOUNT=$1004;LV_REDRAWITEMS=$1015;
type
  TDesktopRedrawGate = class(TInterfacedObject, ICaptureStartupGate, ICaptureStartupDiagnostics)
  private
    FWindows: array of HWND;
    FRequestedTick, FQuietTick: QWord;
    FIconDeadline:QWord;
    FIconViews,FIconRedraws,FIconItems,FIconFailures,FPendingPaints:Cardinal;
    procedure Remember(Wnd: HWND);
  public
    constructor Create;
    function Ready: Boolean;
    function Description:string;
  end;

function RedrawListViewItems(Wnd:HWND; Deadline:QWord; out Count:Cardinal):Boolean;
var Reply:DWORD_PTR;
  function BoundedSend(Msg:UINT; W:WPARAM; L:LPARAM):Boolean;
  var NowTick,Remaining:QWord;
  begin
    NowTick:=GetTickCount64;
    if NowTick>=Deadline then Exit(False);
    Remaining:=Deadline-NowTick;
    if Remaining>100 then Remaining:=100;
    Reply:=0;
    Result:=SendMessageTimeoutW(Wnd,Msg,W,L,SMTO_ABORTIFHUNG or SMTO_BLOCK,
      Cardinal(Remaining),@Reply)<>0;
  end;
begin
  Count:=0;Result:=False;
  if not IsWindow(Wnd) then Exit;
  if not BoundedSend(LV_GETITEMCOUNT,0,0) or (Reply>100000) then Exit;
  Count:=Cardinal(Reply);
  if Count=0 then Exit(True);
  Result:=BoundedSend(LV_REDRAWITEMS,0,Count-1) and (Reply<>0);
end;

function WindowClass(Wnd:HWND):UnicodeString;
var Buffer:array[0..127] of WideChar; N:Integer;
begin
  N:=GetClassNameW(Wnd,@Buffer[0],Length(Buffer));
  SetString(Result,PWideChar(@Buffer[0]),N);
end;

function IsDesktopIconList(Wnd:HWND):Boolean;
var Parent,Root:HWND;ShellPID,WindowPID:DWORD;RootClass:UnicodeString;
begin
  Result:=False;
  if WindowClass(Wnd)<>'SysListView32' then Exit;
  Parent:=GetParent(Wnd);
  if WindowClass(Parent)<>'SHELLDLL_DefView' then Exit;
  Root:=GetAncestor(Parent,GA_ROOT);RootClass:=WindowClass(Root);
  if (RootClass<>'Progman') and (RootClass<>'WorkerW') then Exit;
  ShellPID:=0;WindowPID:=0;
  GetWindowThreadProcessId(GetShellWindow,@ShellPID);
  GetWindowThreadProcessId(Wnd,@WindowPID);
  Result:=(ShellPID<>0) and (WindowPID=ShellPID);
end;

procedure TDesktopRedrawGate.Remember(Wnd: HWND);
var N: SizeInt; Count:Cardinal;
begin
  if not IsWindowVisible(Wnd) or IsIconic(Wnd) then Exit;
  N := Length(FWindows);
  SetLength(FWindows, N + 1);
  FWindows[N] := Wnd;
  if IsDesktopIconList(Wnd) then begin
    Inc(FIconViews);
    if RedrawListViewItems(Wnd,FIconDeadline,Count) then begin
      Inc(FIconRedraws);Inc(FIconItems,Count);
    end else Inc(FIconFailures);
  end;
end;

function CollectChild(Wnd: HWND; Data: LPARAM): BOOL; stdcall;
begin
  TDesktopRedrawGate(Pointer(Data)).Remember(Wnd);
  Result := True;
end;

function RedrawTopLevel(Wnd: HWND; Data: LPARAM): BOOL; stdcall;
begin
  Result := True;
  if not IsWindowVisible(Wnd) or IsIconic(Wnd) then Exit;
  TDesktopRedrawGate(Pointer(Data)).Remember(Wnd);
  EnumChildWindows(Wnd, @CollectChild, Data);
  RedrawWindow(Wnd, nil, 0, RDW_INVALIDATE or RDW_ERASE or RDW_FRAME or RDW_ALLCHILDREN);
end;

constructor TDesktopRedrawGate.Create;
begin
  inherited Create;
  FIconDeadline:=GetTickCount64+300;
  { The desktop itself requires RDW_ERASE; Explorer's icon list is a child of
    a top-level shell window and is also included explicitly by enumeration. }
  RedrawWindow(GetDesktopWindow, nil, 0, RDW_INVALIDATE or RDW_ERASE);
  EnumWindows(@RedrawTopLevel, LPARAM(Self));
  FRequestedTick := GetTickCount64;
end;

function TDesktopRedrawGate.Ready: Boolean;
var Wnd: HWND; NowTick: QWord;
begin
  Result := False;
  NowTick := GetTickCount64;
  if NowTick - FRequestedTick < 100 then Exit;
  FPendingPaints:=0;
  for Wnd in FWindows do
    if IsWindow(Wnd) and IsWindowVisible(Wnd) and not IsIconic(Wnd) and
      GetUpdateRect(Wnd, nil, False) then
    begin
      Inc(FPendingPaints);
    end;
  if FPendingPaints<>0 then begin FQuietTick:=0;Exit;end;
  if FQuietTick = 0 then FQuietTick := NowTick;
  { Allow a short compositor settling interval after paint regions clear.
    This is best effort, not proof that every application's GPU rendering is
    complete. DwmFlush would only flush the caller, not the entire desktop. }
  Result := NowTick - FQuietTick >= 50;
end;

function TDesktopRedrawGate.Description:string;
begin
  Result:=Format('Explorer icon views=%d, item redraws=%d, items=%d, failures=%d, pending paint windows=%d',
    [FIconViews,FIconRedraws,FIconItems,FIconFailures,FPendingPaints]);
end;

function RequestWindowsDesktopRedraw: ICaptureStartupGate;
begin Result := TDesktopRedrawGate.Create;end;
end.
