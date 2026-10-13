unit WindowsLocalBannerInput;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, Windows, LetsAssistSessionIndicator;
const
  WM_LOCAL_BANNER_CLICK = WM_APP + $462;
type
  ELocalBannerInput = class(Exception);
  { The hook has its own message loop: rendering or a modal dialog on the UI
    thread must not delay local suspension or make Windows remove the hook. }
  TWindowsLocalBannerInput = class(TThread)
  private
    FLock: TRTLCriticalSection;
    FReady: THandle;
    FHook: HHOOK;
    FError: DWORD;
    FWindow: HWND;
    FCookie: WPARAM;
    FBounds: TRect;
    FEnabled: Boolean;
    FGesture: TLocalBannerGesture;
  protected
    procedure Execute; override;
  public
    constructor Create(AWindow: HWND; ACookie: WPARAM = 0);
    destructor Destroy; override;
    procedure Configure(const ABounds: TRect; AEnabled: Boolean);
    function FilterMouse(AMessage: UINT; const APoint: TPoint;
      AInjected: Boolean): Boolean;
  end;
implementation
type
  PBannerMouseInput = ^TBannerMouseInput;
  TBannerMouseInput = record
    Point: TPoint;
    MouseData, Flags, Time: DWORD;
    ExtraInfo: ULONG_PTR;
  end;
function ReadThreadMessage(var Message:TMsg;Window:HWND;First,Last:UINT):LongInt;stdcall;
  external 'user32.dll' name 'GetMessageW';
threadvar CurrentBannerInput: TWindowsLocalBannerInput;
function BannerMouseHook(Code: Integer; Message: WPARAM; Data: LPARAM): LRESULT; stdcall;
begin
  if (Code = HC_ACTION) and Assigned(CurrentBannerInput) and (Data <> 0) then
    try
      if CurrentBannerInput.FilterMouse(Message, PBannerMouseInput(Data)^.Point,
        (PBannerMouseInput(Data)^.Flags and 1) <> 0) then Exit(1);
    except
      { No Pascal exception may escape through the OS callback. }
    end;
  Result := CallNextHookEx(0, Code, Message, Data);
end;
constructor TWindowsLocalBannerInput.Create(AWindow: HWND; ACookie: WPARAM);
begin
  inherited Create(True);
  InitCriticalSection(FLock);
  FWindow := AWindow;
  FCookie := ACookie;
  FReady := CreateEvent(nil, True, False, nil);
  if FReady = 0 then raise ELocalBannerInput.Create('Cannot create banner input event');
  Start;
  if WaitForSingleObject(FReady, 3000) <> WAIT_OBJECT_0 then
    raise ELocalBannerInput.Create('Local banner input did not start');
  if FHook = 0 then
    raise ELocalBannerInput.Create('Cannot protect the local session banner: ' + SysErrorMessage(FError));
end;
procedure TWindowsLocalBannerInput.Execute;
var Message: TMsg;
begin
  CurrentBannerInput := Self;
  PeekMessage(Message, 0, 0, 0, PM_NOREMOVE); { Create the thread message queue. }
  FHook := SetWindowsHookEx(14 { WH_MOUSE_LL }, @BannerMouseHook, HInstance, 0);
  FError := GetLastError;
  SetEvent(FReady);
  if FHook <> 0 then begin
    while not Terminated and (ReadThreadMessage(Message, 0, 0, 0) > 0) do begin
      TranslateMessage(Message); DispatchMessage(Message);
    end;
    UnhookWindowsHookEx(FHook);
  end;
  CurrentBannerInput := nil;
end;
destructor TWindowsLocalBannerInput.Destroy;
begin
  Terminate;
  if FReady <> 0 then begin
    WaitForSingleObject(FReady, 3000);
    PostThreadMessage(ThreadID, WM_QUIT, 0, 0);
    WaitFor;
    CloseHandle(FReady);
  end;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;
procedure TWindowsLocalBannerInput.Configure(const ABounds: TRect; AEnabled: Boolean);
begin
  EnterCriticalSection(FLock);
  try FBounds := ABounds; FEnabled := AEnabled;
  finally LeaveCriticalSection(FLock); end;
end;
function TWindowsLocalBannerInput.FilterMouse(AMessage: UINT;
  const APoint: TPoint; AInjected: Boolean): Boolean;
var Toggle: Boolean;
begin
  Result := False;
  if (AMessage<>WM_LBUTTONDOWN) and (AMessage<>WM_LBUTTONUP) then Exit;
  EnterCriticalSection(FLock);
  try
    Result := FGesture.Filter(AMessage = WM_LBUTTONDOWN,
      PtInRect(FBounds, APoint), FEnabled and IsWindowVisible(FWindow), AInjected, Toggle);
    if Toggle then PostMessage(FWindow, WM_LOCAL_BANNER_CLICK, FCookie, 0);
  finally LeaveCriticalSection(FLock); end;
end;
end.
