unit WindowsScreenCaptureFactory;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistLog,
  SysUtils;

type
  { Raised when the rectangle being captured is no longer on any screen.

    Distinct from every other capture failure because the answer to it is
    different: there is nothing to retry and nothing to fall back to, and a
    fallback that tries anyway sends a black picture to somebody waiting to be
    helped. }
  EScreenCaptureScreenGone = class(Exception);

function CreateWindowsScreenCapture: IScreenCapture;
{ The logger is optional and is used for one thing: saying why the preferred
  backend was refused.

  Until now that reason was caught and thrown away. Desktop Duplication
  matches its output by exact rectangle, so a screen that has been unplugged
  or rearranged makes it refuse - and the wrapper quietly started GDI instead,
  which reads the same rectangle out of a desktop that no longer contains it
  and returns black. A black picture, no error, and nothing anywhere saying
  what happened. }
function CreateWindowsScreenCaptureForRegion(
  const ARegion: TCaptureRegion;
  const ALogger: ILogger = nil): IScreenCapture;
function CreateWindowsScreenCaptureWithFallback(const APreferred,
  AFallback: IScreenCapture;
  APreferredRetryIntervalMilliseconds: Cardinal = 5000;
  const ALogger: ILogger = nil): IScreenCapture;
function WindowsDisplaySessionKindName: string;
{ True when this process draws into a Remote Desktop session rather than the
  physical console. Capture already branches on it; presentation now does too,
  and for the same underlying reason - the remote session is not a real
  display. }
function WindowsDisplaySessionIsRemote: Boolean;
{ Whether a rectangle is still exactly the bounds of an attached screen.

  Exported because it is the question a capture has to be able to answer about
  itself, and because a question worth asking is worth being able to test. }
function RegionIsOnAnAttachedScreen(const ARegion: TCaptureRegion): Boolean;

implementation

uses
  Windows,
  WindowsDesktopDuplicationCapture,
  WindowsGdiScreenCapture;

type
  TMonitorInfoRecord = record
    cbSize: DWORD;
    rcMonitor: TRect;
    rcWork: TRect;
    dwFlags: DWORD;
  end;

function GetMonitorInfoW(AMonitor: THandle;
  var AInfo: TMonitorInfoRecord): BOOL; stdcall;
  external 'user32' name 'GetMonitorInfoW';

function EnumDisplayMonitorsW(ADC: HDC; AClip: PRect; AProc: Pointer;
  AData: LPARAM): BOOL; stdcall;
  external 'user32' name 'EnumDisplayMonitors';

type
  PRegionSearch = ^TRegionSearch;
  TRegionSearch = record
    Wanted: TCaptureRegion;
    Found: Boolean;
  end;

function MatchRegionProc(AMonitor: THandle; ADC: HDC; ARect: PRect;
  AData: LPARAM): BOOL; stdcall;
var
  Info: TMonitorInfoRecord;
  Search: PRegionSearch;
begin
  Result := True;
  Search := PRegionSearch(AData);
  if Search = nil then
    Exit;
  Info := Default(TMonitorInfoRecord);
  Info.cbSize := SizeOf(Info);
  if not GetMonitorInfoW(AMonitor, Info) then
    Exit;
  if (Info.rcMonitor.Left = Search^.Wanted.Left) and
    (Info.rcMonitor.Top = Search^.Wanted.Top) and
    (Info.rcMonitor.Right - Info.rcMonitor.Left =
      Integer(Search^.Wanted.Width)) and
    (Info.rcMonitor.Bottom - Info.rcMonitor.Top =
      Integer(Search^.Wanted.Height)) then
  begin
    Search^.Found := True;
    Result := False;
  end;
end;

{ Whether the rectangle a capture is aimed at is still a screen.

  Asked at the one moment it matters: when Desktop Duplication has just
  refused. Refusing is what it does when its output no longer exists, and
  falling back to GDI then reads that rectangle out of a desktop which no
  longer contains it - which succeeds, and returns black. Thirty-one seconds
  and two hundred and ninety-nine black frames were sent to somebody waiting
  to be helped, with no fault reported anywhere. }
function RegionIsOnAnAttachedScreen(const ARegion: TCaptureRegion): Boolean;
var
  Search: TRegionSearch;
begin
  Search.Wanted := ARegion;
  Search.Found := False;
  EnumDisplayMonitorsW(0, nil, @MatchRegionProc, LPARAM(@Search));
  Result := Search.Found;
end;

type
  TWindowsScreenCaptureWithFallback = class(TInterfacedObject,
    IScreenCapture)
  private
    FActive: IScreenCapture;
    FDesktopDuplication: IScreenCapture;
    FGdiFallback: IScreenCapture;
    FLogger: ILogger;
    { The rectangle being captured, when the caller knew it. Without it the
      wrapper cannot tell a screen that has gone from a backend having a bad
      moment, and must fall back as it always did. }
    FRegion: TCaptureRegion;
    FRegionKnown: Boolean;
    FNextPreferredRetryTick: QWord;
    FPreferredRetryIntervalMilliseconds: Cardinal;
    FUsingFallback: Boolean;
    procedure Note(ALevel: TLogLevel; const AMessage: string);
    procedure RefuseWhenTheScreenHasGone;
    procedure SchedulePreferredRetry;
    procedure StartFallback;
    function TryRestorePreferred: Boolean;
  public
    constructor Create(const APreferred, AFallback: IScreenCapture;
      APreferredRetryIntervalMilliseconds: Cardinal;
      const ALogger: ILogger);
    { Told which rectangle it is capturing, so that it can tell a screen that
      has been unplugged from a backend that is merely unhappy. }
    procedure WatchRegion(const ARegion: TCaptureRegion);
    destructor Destroy; override;
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

constructor TWindowsScreenCaptureWithFallback.Create(const APreferred,
  AFallback: IScreenCapture; APreferredRetryIntervalMilliseconds: Cardinal;
  const ALogger: ILogger);
begin
  inherited Create;
  if not Assigned(APreferred) or not Assigned(AFallback) then
    raise EArgumentNilException.Create('Capture backends are required');
  FDesktopDuplication := APreferred;
  FGdiFallback := AFallback;
  FPreferredRetryIntervalMilliseconds := APreferredRetryIntervalMilliseconds;
  FLogger := ALogger;
end;

destructor TWindowsScreenCaptureWithFallback.Destroy;
begin
  Stop;
  FGdiFallback := nil;
  FDesktopDuplication := nil;
  inherited Destroy;
end;

function TWindowsScreenCaptureWithFallback.BackendName: string;
begin
  if Assigned(FActive) then
    Result := FActive.BackendName
  else
    Result := 'Windows Desktop Duplication with GDI fallback';
end;

{ Nothing here may raise. A logger that fails must not be the reason a
  capture does not start, which is the whole point of a fallback. }
procedure TWindowsScreenCaptureWithFallback.Note(ALevel: TLogLevel;
  const AMessage: string);
begin
  if not Assigned(FLogger) then
    Exit;
  try
    FLogger.Log(ALevel, AMessage);
  except
    on E: Exception do
      ;
  end;
end;

procedure TWindowsScreenCaptureWithFallback.WatchRegion(
  const ARegion: TCaptureRegion);
begin
  FRegion := ARegion;
  FRegionKnown := True;
end;

{ Raised instead of falling back, when the screen itself has gone.

  A fallback exists to keep a session working when the better way of capturing
  is unavailable. It cannot keep a session working when there is nothing left
  to capture: GDI will happily read a rectangle that is on no screen and
  return black, which looks to everyone like a working session showing an
  empty desktop. Failing here is the honest outcome, and the message is what
  both ends need to be told.

  Falling back to another screen instead was considered and refused: a person
  who chose to share one screen must never find a different one being shown
  because a cable came loose.

  Nothing is logged here, and the whole reason travels in the exception
  instead. This used to say it and then raise, and the raise was reported
  again by whoever ended the session - so one cable produced four identical
  ERROR lines, two of them from here because the worker's recovery attempt
  came straight back and asked again. A fault is worth exactly one line, and
  the place that owns that line is the one that decides the session is over,
  not the one that noticed. }
procedure TWindowsScreenCaptureWithFallback.RefuseWhenTheScreenHasGone;
begin
  if not FRegionKnown then
    Exit;
  if RegionIsOnAnAttachedScreen(FRegion) then
    Exit;
  raise EScreenCaptureScreenGone.CreateFmt('the screen being captured ' +
    '(%dx%d at %d,%d) is no longer attached, so capture stopped rather ' +
    'than sending an empty picture',
    [FRegion.Width, FRegion.Height, FRegion.Left, FRegion.Top]);
end;

procedure TWindowsScreenCaptureWithFallback.Start;
begin
  if Assigned(FActive) then
    Exit;
  try
    FDesktopDuplication.Start;
    FActive := FDesktopDuplication;
    FUsingFallback := False;
    FNextPreferredRetryTick := 0;
  except
    on E: EScreenCaptureScreenGone do
      raise;
    on E: Exception do
    begin
      { Asked before the fallback, not after. Desktop Duplication refusing is
        the first and only notice that the screen has gone. }
      RefuseWhenTheScreenHasGone;
      { Said, not swallowed.

        This is where a picture silently becomes black. Desktop Duplication
        matches its output by exact rectangle, so a screen that has been
        unplugged or moved makes it refuse here; GDI then starts and reads
        that same rectangle out of a desktop which no longer contains it. The
        session goes on, the frames arrive, and every one of them is empty.
        The reason was caught and dropped, so nothing anywhere said why. }
      Note(llWarning, 'Desktop Duplication refused to start and screen ' +
        'capture fell back to GDI: ' + E.Message);
      FDesktopDuplication.Stop;
      StartFallback;
    end;
  end;
end;

procedure TWindowsScreenCaptureWithFallback.StartFallback;
begin
  FGdiFallback.Start;
  FActive := FGdiFallback;
  FUsingFallback := True;
  SchedulePreferredRetry;
end;

procedure TWindowsScreenCaptureWithFallback.SchedulePreferredRetry;
begin
  if FPreferredRetryIntervalMilliseconds = 0 then
    FNextPreferredRetryTick := 0
  else
    FNextPreferredRetryTick := GetTickCount64 +
      FPreferredRetryIntervalMilliseconds;
end;

function TWindowsScreenCaptureWithFallback.TryRestorePreferred: Boolean;
begin
  Result := False;
  if not FUsingFallback or (FNextPreferredRetryTick = 0) or
    (GetTickCount64 < FNextPreferredRetryTick) then
    Exit;
  try
    FDesktopDuplication.Stop;
    FDesktopDuplication.Start;
    try
      FGdiFallback.Stop;
    except
      { A working preferred backend must not be discarded because fallback
        cleanup failed. }
    end;
    FActive := FDesktopDuplication;
    FUsingFallback := False;
    FNextPreferredRetryTick := 0;
    Result := True;
  except
    on E: Exception do
    begin
      try
        FDesktopDuplication.Stop;
      except
        { The next timed retry starts from a clean best-effort state. }
      end;
      FActive := FGdiFallback;
      FUsingFallback := True;
      SchedulePreferredRetry;
    end;
  end;
end;

procedure TWindowsScreenCaptureWithFallback.Stop;
begin
  if Assigned(FActive) then
    FActive.Stop;
  FActive := nil;
  FUsingFallback := False;
  FNextPreferredRetryTick := 0;
end;

function TWindowsScreenCaptureWithFallback.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  if not Assigned(FActive) then
    raise Exception.Create('Windows screen capture is not active');
  if FUsingFallback then
    TryRestorePreferred;
  try
    Result := FActive.CaptureFrame(AFrame);
    { AcquireNextFrame timeouts and pointer-only updates are normal. They do
      not mean Desktop Duplication is broken and must never trigger GDI. }
  except
    on E: EScreenCaptureScreenGone do
      raise;
    on E: Exception do
    begin
      if FUsingFallback then
        raise;
      { The screen going away mid-session arrives here rather than at Start,
        and produces the same black picture if it is not asked about. }
      RefuseWhenTheScreenHasGone;
      Note(llWarning, 'Desktop Duplication failed while capturing and ' +
        'screen capture fell back to GDI: ' + E.Message);
      ClearCaptureFrame(AFrame);
      FDesktopDuplication.Stop;
      StartFallback;
      Result := FActive.CaptureFrame(AFrame);
    end;
  end;
end;

function TWindowsScreenCaptureWithFallback.IsActive: Boolean;
begin
  Result := Assigned(FActive) and FActive.IsActive;
end;

function CreateWindowsScreenCapture: IScreenCapture;
begin
  Result := CreateWindowsScreenCaptureForRegion(CreateCaptureRegion(0, 0,
    GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)));
end;

function CreateWindowsScreenCaptureForRegion(
  const ARegion: TCaptureRegion;
  const ALogger: ILogger): IScreenCapture;
var
  Wrapper: TWindowsScreenCaptureWithFallback;
begin
  ValidateCaptureRegion(ARegion);
  if GetSystemMetrics(SM_REMOTESESSION) <> 0 then
  begin
    { A Remote Desktop session has no Desktop Duplication to prefer, so there
      is no wrapper and nothing to refuse: its single screen is whatever the
      session was given, and it does not get unplugged. }
    Result := TWindowsGdiScreenCapture.Create(ARegion);
    Exit;
  end;
  Wrapper := TWindowsScreenCaptureWithFallback.Create(
    TWindowsDesktopDuplicationCapture.Create(ARegion),
    TWindowsGdiScreenCapture.Create(ARegion), 5000, ALogger);
  { Told what it is aiming at, which is what lets it tell a screen that has
    gone from a backend having a bad moment. }
  Wrapper.WatchRegion(ARegion);
  Result := Wrapper;
end;

function CreateWindowsScreenCaptureWithFallback(const APreferred,
  AFallback: IScreenCapture;
  APreferredRetryIntervalMilliseconds: Cardinal;
  const ALogger: ILogger): IScreenCapture;
begin
  Result := TWindowsScreenCaptureWithFallback.Create(APreferred, AFallback,
    APreferredRetryIntervalMilliseconds, ALogger);
end;

function WindowsDisplaySessionIsRemote: Boolean;
begin
  Result := GetSystemMetrics(SM_REMOTESESSION) <> 0;
end;

function WindowsDisplaySessionKindName: string;
begin
  if WindowsDisplaySessionIsRemote then
    Result := 'RDP'
  else
    Result := 'console';
end;

end.
