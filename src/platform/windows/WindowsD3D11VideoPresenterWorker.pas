unit WindowsD3D11VideoPresenterWorker;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  Classes,
  LetsAssistVideoDecoderIntf,
  SysUtils,
  Windows;

type
  TVideoPresenterWorkerStatistics = record
    FramesQueued: QWord;
    FramesPresented: QWord;
    FramesReplaced: QWord;
    TargetRebinds: QWord;
    ResizeCount: QWord;
    { Times the frame-latency object did not signal within its budget, and
      presents the swap chain accepted while showing nothing. Either one
      growing while frames keep arriving is the signature of a presentation
      surface that has gone away without saying so. }
    FrameLatencyWaitTimeouts: QWord;
    OccludedPresents: QWord;
    { The cadence presentation has backed off to, and the furthest it went.
      Zero means the display is keeping up and the pacing is inert. }
    PresentIntervalMilliseconds: QWord;
    MaximumPresentIntervalMilliseconds: QWord;
    LastQueueAgeMilliseconds: QWord;
    MaximumQueueAgeMilliseconds: QWord;
    LastResizeDurationMilliseconds: QWord;
    MaximumResizeDurationMilliseconds: QWord;
    LastVideoProcessorDurationMilliseconds: QWord;
    MaximumVideoProcessorDurationMilliseconds: QWord;
    LastPresentDurationMilliseconds: QWord;
    MaximumPresentDurationMilliseconds: QWord;
    { The geometry the video processor was last configured for, and the
      adapter serving it. A blit time only becomes evidence once it can be
      divided by the pixels it had to produce. }
    InputWidth: Cardinal;
    InputHeight: Cardinal;
    OutputWidth: Cardinal;
    OutputHeight: Cardinal;
    AdapterDescription: string;
    LastError: string;
  end;

  TWindowsD3D11VideoPresenterWorker = class;

  TWindowsD3D11VideoPresenterThread = class(TThread)
  private
    FOwner: TWindowsD3D11VideoPresenterWorker;
  protected
    procedure Execute; override;
  public
    constructor Create(AOwner: TWindowsD3D11VideoPresenterWorker);
  end;

  TWindowsD3D11VideoPresenterWorker = class(TInterfacedObject,
    IDecodedVideoFrameSink)
  private
    FLock: TRTLCriticalSection;
    FPendingHeight: Cardinal;
    FPendingIsSurface: Boolean;
    FPendingPixels: TBytes;
    FPendingQueuedAt: QWord;
    FPendingStride: Cardinal;
    FPendingSurface: IDecodedVideoFrameSurface;
    FPendingWidth: Cardinal;
    FResizePending: Boolean;
    FRequestedWindow: HWND;
    FStatistics: TVideoPresenterWorkerStatistics;
    FStopEvent: THandle;
    FThread: TWindowsD3D11VideoPresenterThread;
    FTargetChangePending: Boolean;
    FWakeEvent: THandle;
    FWindow: HWND;
    procedure WorkerExecute;
  public
    constructor Create(AWindow: HWND);
    destructor Destroy; override;
    function QueueBgra(const APixels: TBytes; AWidth, AHeight,
      AStride: Cardinal): Boolean;
    function QueueD3D11Surface(const ASurface: IDecodedVideoFrameSurface;
      AWidth, AHeight: Cardinal): Boolean;
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
    procedure RequestResize;
    procedure SetTargetWindow(AWindow: HWND);
    function Statistics: TVideoPresenterWorkerStatistics;
  end;

{ The pacing arithmetic, separated so it can be checked without a display that
  refuses to retire frames. ATimedOut is one frame-latency wait that expired;
  the result is the interval to hold before the next present. }
const
  { One clean second buys back one step of pacing while the interval is still
    above the level that last failed — that part is only shedding overshoot,
    and it can be quick. Public because the test has to exercise the real
    thresholds rather than restate the numbers and drift away from them. }
  PRESENT_RECOVERY_QUIET_MS = 1000;
  { Below the level that last timed out, a step is unproven territory and
    costs three clean seconds instead of one. 0.3.96 asked five, and its own
    session showed the price: forty seconds without a single timeout to come
    down from 190 ms to 110, two and a half minutes of the session spent
    crawling back from one burst at the start of a drag. The display was
    coping the whole time. }
  PRESENT_CAUTIOUS_QUIET_MS = 3000;
  { Recovery gives back a fifth of the interval rather than a fixed step, so a
    large overshoot is shed quickly and the approach to the wall slows down on
    its own. A fixed 10 ms is the wrong shape at both ends: interminable from
    200, and a reckless stride at 40. }
  PRESENT_RECOVERY_FRACTION = 5;

function NextPresentInterval(ACurrentMilliseconds: QWord; ATimedOut: Boolean;
  AMillisecondsSinceTimeout, ARequiredQuietMilliseconds: QWord): QWord;
{ The whole pacing decision, bookkeeping included, so the worker and its test
  drive the same code instead of two copies that drift apart. 0.3.94 shipped
  with the arithmetic correct and the bookkeeping wrong, and a test that only
  knew the arithmetic could not see it.

  AFailingIntervalMilliseconds remembers the interval at which the display
  last failed to keep up. Above it, recovery is only shedding overshoot and
  moves at a second a step; at or below it, each step is unproven and costs
  five. }
procedure UpdatePresentPacing(var AIntervalMilliseconds: QWord;
  var ALastTimeoutTick: QWord; var AFailingIntervalMilliseconds: QWord;
  ATimedOut: Boolean; ANowTick: QWord);

implementation

uses
  D3D11DxgiMinimal,
  WindowsD3D11VideoPresenter;

const
  { Long enough that a healthy swap chain always signals first, so the latency
    gate keeps doing its job; short enough that a stalled one degrades to a
    visibly slower picture rather than a frozen one.

    A healthy chain signals within about a frame interval, so at 60 Hz any
    value well above 16 ms leaves the gate untouched and this timeout only
    governs the stalled case, where it sets the floor on the picture rate. In
    a Remote Desktop session frame retirement stalls for seconds after the
    window is recreated, and 0.3.87's 250 ms held the assistant at 4-7 FPS for
    the duration. 100 ms roughly doubles that floor at no cost to the healthy
    path. Presenting faster than the chain retires cannot run away: with a
    maximum frame latency of one, Present applies its own back pressure. }
  FRAME_LATENCY_WAIT_TIMEOUT_MS = 100;

  { Pacing for a display that cannot retire what we hand it. Every latency
    timeout means the previous frame is still not on screen, so presenting the
    next one only pushes it into a queue that is already full: the blit then
    blocks on a back buffer that is not free, and since the blit and DXVA
    decoding share the D3D11 device, the decoder is dragged down with it. That
    is the whole 0.3.88-0.3.92 chain, measured in a Remote Desktop session at
    full screen — 149 timeouts, the blit reaching 250 ms, one Present of
    2672 ms, and the decoder collapsing behind it. On a physical console the
    same build never times out once, so this path must stay inert there.

    Backing off trades rate for evenness. The maximum is a floor of five frames
    a second: low enough to be worth having, high enough that a genuinely dead
    display still looks wrong rather than quietly slow.

    Recovery is governed by a quiet period rather than by successful waits, and
    0.3.93 got that wrong in a way its own logs exposed. Decaying on every
    signal looks symmetric but is not: timeouts were about three per cent of
    iterations even while the display was visibly failing, so roughly thirty
    successes followed each one and removed far more than it had added. The
    interval reached 135 ms once and then sat at zero through another
    seventy-six timeouts. Elapsed time is the honest measure of whether a
    display has recovered; a count of signals is not. }
  PRESENT_BACKOFF_STEP_MS = 25;
  PRESENT_BACKOFF_RECOVERY_MS = 10;
  PRESENT_BACKOFF_MAXIMUM_MS = 200;


constructor TWindowsD3D11VideoPresenterThread.Create(
  AOwner: TWindowsD3D11VideoPresenterWorker);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FOwner := AOwner;
end;

procedure TWindowsD3D11VideoPresenterThread.Execute;
begin
  FOwner.WorkerExecute;
end;

constructor TWindowsD3D11VideoPresenterWorker.Create(AWindow: HWND);
begin
  inherited Create;
  if (AWindow = 0) or not IsWindow(AWindow) then
    raise EArgumentException.Create('Video presentation window is invalid');
  InitCriticalSection(FLock);
  FWindow := AWindow;
  FRequestedWindow := AWindow;
  try
    FStopEvent := CreateEvent(nil, True, False, nil);
    if FStopEvent = 0 then
      RaiseLastOSError;
    FWakeEvent := CreateEvent(nil, False, False, nil);
    if FWakeEvent = 0 then
      RaiseLastOSError;
    FThread := TWindowsD3D11VideoPresenterThread.Create(Self);
    FThread.Start;
  except
    if FWakeEvent <> 0 then
      CloseHandle(FWakeEvent);
    if FStopEvent <> 0 then
      CloseHandle(FStopEvent);
    DoneCriticalSection(FLock);
    raise;
  end;
end;

destructor TWindowsD3D11VideoPresenterWorker.Destroy;
begin
  if FStopEvent <> 0 then
    SetEvent(FStopEvent);
  if FWakeEvent <> 0 then
    SetEvent(FWakeEvent);
  if Assigned(FThread) then
  begin
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  EnterCriticalSection(FLock);
  try
    FPendingSurface := nil;
    FPendingPixels := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
  if FWakeEvent <> 0 then
    CloseHandle(FWakeEvent);
  if FStopEvent <> 0 then
    CloseHandle(FStopEvent);
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function NextPresentInterval(ACurrentMilliseconds: QWord; ATimedOut: Boolean;
  AMillisecondsSinceTimeout, ARequiredQuietMilliseconds: QWord): QWord;
var
  Step: QWord;
begin
  if ATimedOut then
  begin
    if ACurrentMilliseconds + PRESENT_BACKOFF_STEP_MS >
      PRESENT_BACKOFF_MAXIMUM_MS then
      Result := PRESENT_BACKOFF_MAXIMUM_MS
    else
      Result := ACurrentMilliseconds + PRESENT_BACKOFF_STEP_MS;
    Exit;
  end;
  { A signal on its own proves nothing: they arrive by the dozen between
    timeouts even while the display is failing. Only a stretch of wall-clock
    time with no timeout at all is evidence that it has recovered. }
  if AMillisecondsSinceTimeout < ARequiredQuietMilliseconds then
    Exit(ACurrentMilliseconds);
  Step := ACurrentMilliseconds div PRESENT_RECOVERY_FRACTION;
  if Step < PRESENT_BACKOFF_RECOVERY_MS then
    Step := PRESENT_BACKOFF_RECOVERY_MS;
  if ACurrentMilliseconds > Step then
    Result := ACurrentMilliseconds - Step
  else
    Result := 0;
end;

procedure UpdatePresentPacing(var AIntervalMilliseconds: QWord;
  var ALastTimeoutTick: QWord; var AFailingIntervalMilliseconds: QWord;
  ATimedOut: Boolean; ANowTick: QWord);
var
  PreviousMilliseconds: QWord;
  QuietMilliseconds: QWord;
  RequiredQuietMilliseconds: QWord;
begin
  if ATimedOut then
  begin
    { This interval was not enough. Keep the worst such level seen, not the
      latest: a timeout at 80 ms after the pacing has decayed says nothing
      about the 190 ms that a heavy drag needed, and overwriting the memory
      with the smaller number destroys it exactly when re-entry needs it. }
    if AIntervalMilliseconds > AFailingIntervalMilliseconds then
      AFailingIntervalMilliseconds := AIntervalMilliseconds;
    ALastTimeoutTick := ANowTick;
    AIntervalMilliseconds :=
      NextPresentInterval(AIntervalMilliseconds, True, 0, 0);
    { Re-entry is where 0.3.96 hurt the decoder. Climbing back from a released
      interval at 25 ms a timeout takes six of them to reach a useful level,
      and its log shows the price: every overflow burst falls in the twelve
      seconds during which the pacing was grinding along the boundary at 95,
      90, 80, 70 ms. Going straight back to the level already known to work
      makes crossing the wall cost one crossing instead of a series. }
    if AIntervalMilliseconds < AFailingIntervalMilliseconds then
      AIntervalMilliseconds := AFailingIntervalMilliseconds;
    if AIntervalMilliseconds > PRESENT_BACKOFF_MAXIMUM_MS then
      AIntervalMilliseconds := PRESENT_BACKOFF_MAXIMUM_MS;
    Exit;
  end;
  if ALastTimeoutTick = 0 then
    QuietMilliseconds := PRESENT_RECOVERY_QUIET_MS
  else if ANowTick >= ALastTimeoutTick then
    QuietMilliseconds := ANowTick - ALastTimeoutTick
  else
    QuietMilliseconds := 0;
  if AIntervalMilliseconds > AFailingIntervalMilliseconds then
    RequiredQuietMilliseconds := PRESENT_RECOVERY_QUIET_MS
  else
    RequiredQuietMilliseconds := PRESENT_CAUTIOUS_QUIET_MS;
  PreviousMilliseconds := AIntervalMilliseconds;
  AIntervalMilliseconds := NextPresentInterval(AIntervalMilliseconds, False,
    QuietMilliseconds, RequiredQuietMilliseconds);
  { Only a step actually taken restarts the clock. Restarting it on every
    signal makes the quiet second unreachable, because signals arrive far more
    often than one a second: the pacing then never comes back down and the
    picture stays at five frames a second until the window is recreated. That
    is what 0.3.94 did, and its own Remote Desktop log showed the interval
    pinned at 200 ms through forty seconds without a single timeout. }
  if AIntervalMilliseconds <> PreviousMilliseconds then
    ALastTimeoutTick := ANowTick;
end;

function TWindowsD3D11VideoPresenterWorker.QueueBgra(
  const APixels: TBytes; AWidth, AHeight, AStride: Cardinal): Boolean;
begin
  Result := (AWidth > 0) and (AHeight > 0) and (AStride >= AWidth * 4) and
    (QWord(Length(APixels)) >= QWord(AStride) * AHeight);
  if not Result then
    Exit;
  EnterCriticalSection(FLock);
  try
    if FStatistics.LastError <> '' then
      Exit(False);
    if Assigned(FPendingSurface) or (Length(FPendingPixels) > 0) then
      Inc(FStatistics.FramesReplaced);
    FPendingSurface := nil;
    FPendingPixels := Copy(APixels);
    FPendingIsSurface := False;
    FPendingWidth := AWidth;
    FPendingHeight := AHeight;
    FPendingStride := AStride;
    FPendingQueuedAt := GetTickCount64;
    Inc(FStatistics.FramesQueued);
  finally
    LeaveCriticalSection(FLock);
  end;
  SetEvent(FWakeEvent);
end;

function TWindowsD3D11VideoPresenterWorker.QueueD3D11Surface(
  const ASurface: IDecodedVideoFrameSurface; AWidth,
  AHeight: Cardinal): Boolean;
var
  Access: ID3D11DecodedFrameSurfaceAccess;
begin
  Result := Assigned(ASurface) and (AWidth > 0) and (AHeight > 0) and
    Supports(ASurface, ID3D11DecodedFrameSurfaceAccess, Access);
  if not Result then
    Exit;
  EnterCriticalSection(FLock);
  try
    if FStatistics.LastError <> '' then
      Exit(False);
    if Assigned(FPendingSurface) or (Length(FPendingPixels) > 0) then
      Inc(FStatistics.FramesReplaced);
    FPendingPixels := nil;
    FPendingSurface := ASurface;
    FPendingIsSurface := True;
    FPendingWidth := AWidth;
    FPendingHeight := AHeight;
    FPendingStride := 0;
    FPendingQueuedAt := GetTickCount64;
    Inc(FStatistics.FramesQueued);
  finally
    LeaveCriticalSection(FLock);
  end;
  SetEvent(FWakeEvent);
end;

procedure TWindowsD3D11VideoPresenterWorker.ConsumeDecodedFrame(
  const AFrame: TDecodedVideoFrame);
begin
  if Assigned(AFrame.Surface) then
    QueueD3D11Surface(AFrame.Surface, AFrame.Width, AFrame.Height)
  else if Length(AFrame.Pixels) > 0 then
    QueueBgra(AFrame.Pixels, AFrame.Width, AFrame.Height, AFrame.Stride);
end;

procedure TWindowsD3D11VideoPresenterWorker.RequestResize;
begin
  EnterCriticalSection(FLock);
  try
    if FStatistics.LastError = '' then
      FResizePending := True;
  finally
    LeaveCriticalSection(FLock);
  end;
  SetEvent(FWakeEvent);
end;

procedure TWindowsD3D11VideoPresenterWorker.SetTargetWindow(AWindow: HWND);
begin
  if (AWindow = 0) or not IsWindow(AWindow) then
    Exit;
  EnterCriticalSection(FLock);
  try
    if FRequestedWindow <> AWindow then
    begin
      FRequestedWindow := AWindow;
      FTargetChangePending := True;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  SetEvent(FWakeEvent);
end;

function TWindowsD3D11VideoPresenterWorker.Statistics:
  TVideoPresenterWorkerStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TWindowsD3D11VideoPresenterWorker.WorkerExecute;
var
  Handles: array[0..1] of THandle;
  Height: Cardinal;
  CumulativeResizeCount: QWord;
  IsSurface: Boolean;
  LastHeight: Cardinal;
  LastIsSurface: Boolean;
  LastPixels: TBytes;
  LastStride: Cardinal;
  LastSurface: IDecodedVideoFrameSurface;
  LastWidth: Cardinal;
  Pixels: TBytes;
  Presenter: TWindowsD3D11VideoPresenter;
  PreviousPresenterResizeCount: QWord;
  QueuedAt: QWord;
  QueueAge: QWord;
  ElapsedSincePresent: QWord;
  LastPresentTick: QWord;
  FailingIntervalMilliseconds: QWord;
  LastTimeoutTick: QWord;
  PresentIntervalMilliseconds: QWord;
  ResizePending: Boolean;
  Stride: Cardinal;
  Surface: IDecodedVideoFrameSurface;
  TargetChanged: Boolean;
  WaitResult: DWORD;
  Width: Cardinal;
begin
  Presenter := TWindowsD3D11VideoPresenter.Create;
  LastIsSurface := False;
  LastSurface := nil;
  LastPixels := nil;
  LastWidth := 0;
  LastHeight := 0;
  LastStride := 0;
  CumulativeResizeCount := 0;
  PreviousPresenterResizeCount := 0;
  LastPresentTick := 0;
  FailingIntervalMilliseconds := 0;
  LastTimeoutTick := 0;
  PresentIntervalMilliseconds := 0;
  try
    Handles[0] := FStopEvent;
    Handles[1] := FWakeEvent;
    while True do
    begin
      WaitResult := WaitForMultipleObjects(2, @Handles[0], False, INFINITE);
      if WaitResult = WAIT_OBJECT_0 then
        Break;
      if WaitResult <> WAIT_OBJECT_0 + 1 then
        raise EWindowsD3D11VideoPresenter.CreateFmt(
          'Presenter worker wait failed: %d', [WaitResult]);

      EnterCriticalSection(FLock);
      try
        TargetChanged := FTargetChangePending;
        if TargetChanged then
        begin
          FWindow := FRequestedWindow;
          FTargetChangePending := False;
          Inc(FStatistics.TargetRebinds);
        end;
      finally
        LeaveCriticalSection(FLock);
      end;
      if TargetChanged then
      begin
        Presenter.Reset;
        PreviousPresenterResizeCount := 0;
        { A new swap chain has shown nothing yet, so it has earned neither the
          restraint nor the benefit of the doubt. Start it clean. }
        PresentIntervalMilliseconds := 0;
        LastTimeoutTick := 0;
        FailingIntervalMilliseconds := 0;
        EnterCriticalSection(FLock);
        try
          FStatistics.PresentIntervalMilliseconds := 0;
        finally
          LeaveCriticalSection(FLock);
        end;
      end;

      { Border-style changes can destroy the child HWND before the UI thread
        publishes its replacement. Keep the newest pending frame and wait for
        SetTargetWindow instead of treating this transient state as fatal. }
      if (FWindow = 0) or not IsWindow(FWindow) then
        Continue;

      { The frame-latency object signals when the adapter has finished
        presenting. If presentation stops — the window is no longer composed,
        which happens in a Remote Desktop session — it is never signalled
        again, and an unbounded wait here parks the worker for good: frames
        keep arriving and replacing each other, nothing is ever shown, and
        nothing is logged. The wait is therefore bounded, and a timeout
        presents anyway: losing the latency gate costs a little smoothness,
        losing the worker costs the session. }
      if not TargetChanged and (Presenter.FrameLatencyWaitableObject <> 0) then
      begin
        Handles[1] := Presenter.FrameLatencyWaitableObject;
        WaitResult := WaitForMultipleObjects(2, @Handles[0], False,
          FRAME_LATENCY_WAIT_TIMEOUT_MS);
        Handles[1] := FWakeEvent;
        if WaitResult = WAIT_OBJECT_0 then
          Break;
        if WaitResult = WAIT_TIMEOUT then
        begin
          UpdatePresentPacing(PresentIntervalMilliseconds, LastTimeoutTick,
            FailingIntervalMilliseconds, True, GetTickCount64);
          EnterCriticalSection(FLock);
          try
            Inc(FStatistics.FrameLatencyWaitTimeouts);
            FStatistics.PresentIntervalMilliseconds :=
              PresentIntervalMilliseconds;
            if PresentIntervalMilliseconds >
              FStatistics.MaximumPresentIntervalMilliseconds then
              FStatistics.MaximumPresentIntervalMilliseconds :=
                PresentIntervalMilliseconds;
          finally
            LeaveCriticalSection(FLock);
          end;
        end
        else if WaitResult = WAIT_OBJECT_0 + 1 then
        begin
          { The display retired a frame within its budget, so give some of the
            rate back. }
          UpdatePresentPacing(PresentIntervalMilliseconds, LastTimeoutTick,
            FailingIntervalMilliseconds, False, GetTickCount64);
          EnterCriticalSection(FLock);
          try
            FStatistics.PresentIntervalMilliseconds :=
              PresentIntervalMilliseconds;
          finally
            LeaveCriticalSection(FLock);
          end;
        end
        else
          raise EWindowsD3D11VideoPresenter.CreateFmt(
            'DXGI frame-latency wait failed: %d', [WaitResult]);
      end;

      { Hold the cadence the display has shown it can sustain. Frames arriving
        during the pause replace each other in the mailbox below, so what gets
        shown afterwards is the newest one rather than the one that happened to
        be waiting when the pause began — the picture is slower, not staler.
        The wait is on the stop event so shutdown stays immediate. }
      if PresentIntervalMilliseconds > 0 then
      begin
        ElapsedSincePresent := GetTickCount64 - LastPresentTick;
        if ElapsedSincePresent < PresentIntervalMilliseconds then
        begin
          WaitResult := WaitForSingleObject(FStopEvent,
            DWORD(PresentIntervalMilliseconds - ElapsedSincePresent));
          if WaitResult = WAIT_OBJECT_0 then
            Break;
        end;
      end;

      Surface := nil;
      Pixels := nil;
      EnterCriticalSection(FLock);
      try
        IsSurface := FPendingIsSurface;
        Surface := FPendingSurface;
        Pixels := FPendingPixels;
        Width := FPendingWidth;
        Height := FPendingHeight;
        Stride := FPendingStride;
        QueuedAt := FPendingQueuedAt;
        ResizePending := FResizePending;
        FPendingSurface := nil;
        FPendingPixels := nil;
        FPendingWidth := 0;
        FPendingHeight := 0;
        FPendingStride := 0;
        FPendingQueuedAt := 0;
        FResizePending := False;
      finally
        LeaveCriticalSection(FLock);
      end;

      if Assigned(Surface) or (Length(Pixels) > 0) then
      begin
        if QueuedAt <= GetTickCount64 then
          QueueAge := GetTickCount64 - QueuedAt
        else
          QueueAge := 0;
        LastIsSurface := IsSurface;
        LastSurface := Surface;
        LastPixels := Pixels;
        LastWidth := Width;
        LastHeight := Height;
        LastStride := Stride;
        try
          if IsSurface then
          begin
            if not Presenter.PresentD3D11Surface(FWindow, Surface, Width,
              Height) then
              raise EWindowsD3D11VideoPresenter.Create(
                'Presenter worker rejected a D3D11 surface');
          end
          else
            Presenter.PresentBgra(FWindow, Pixels, Width, Height, Stride);
        except
          on E: Exception do
          begin
            if not IsWindow(FWindow) then
              Continue;
            raise;
          end;
        end;
        EnterCriticalSection(FLock);
        try
          Inc(FStatistics.FramesPresented);
          FStatistics.OccludedPresents := Presenter.OccludedPresentCount;
          LastPresentTick := GetTickCount64;
          FStatistics.InputWidth := Presenter.InputWidth;
          FStatistics.InputHeight := Presenter.InputHeight;
          FStatistics.OutputWidth := Presenter.OutputWidth;
          FStatistics.OutputHeight := Presenter.OutputHeight;
          FStatistics.AdapterDescription := Presenter.AdapterDescription;
          FStatistics.LastQueueAgeMilliseconds := QueueAge;
          if QueueAge > FStatistics.MaximumQueueAgeMilliseconds then
            FStatistics.MaximumQueueAgeMilliseconds := QueueAge;
        finally
          LeaveCriticalSection(FLock);
        end;
      end
      else if TargetChanged and
        (Assigned(LastSurface) or (Length(LastPixels) > 0)) then
      begin
        if LastIsSurface then
        begin
          if not Presenter.PresentD3D11Surface(FWindow, LastSurface,
            LastWidth, LastHeight) then
            raise EWindowsD3D11VideoPresenter.Create(
              'Presenter worker rejected the cached D3D11 surface');
        end
        else
          Presenter.PresentBgra(FWindow, LastPixels, LastWidth, LastHeight,
            LastStride);
      end
      else if ResizePending then
        Presenter.PresentLastFrame(FWindow);

      EnterCriticalSection(FLock);
      try
        if Presenter.ResizeCount >= PreviousPresenterResizeCount then
          Inc(CumulativeResizeCount,
            Presenter.ResizeCount - PreviousPresenterResizeCount);
        PreviousPresenterResizeCount := Presenter.ResizeCount;
        FStatistics.ResizeCount := CumulativeResizeCount;
        FStatistics.LastResizeDurationMilliseconds :=
          Presenter.LastResizeDurationMilliseconds;
        if Presenter.MaximumResizeDurationMilliseconds >
          FStatistics.MaximumResizeDurationMilliseconds then
          FStatistics.MaximumResizeDurationMilliseconds :=
            Presenter.MaximumResizeDurationMilliseconds;
        FStatistics.LastVideoProcessorDurationMilliseconds :=
          Presenter.LastVideoProcessorDurationMilliseconds;
        if Presenter.MaximumVideoProcessorDurationMilliseconds >
          FStatistics.MaximumVideoProcessorDurationMilliseconds then
          FStatistics.MaximumVideoProcessorDurationMilliseconds :=
            Presenter.MaximumVideoProcessorDurationMilliseconds;
        FStatistics.LastPresentDurationMilliseconds :=
          Presenter.LastPresentDurationMilliseconds;
        if Presenter.MaximumPresentDurationMilliseconds >
          FStatistics.MaximumPresentDurationMilliseconds then
          FStatistics.MaximumPresentDurationMilliseconds :=
            Presenter.MaximumPresentDurationMilliseconds;
      finally
        LeaveCriticalSection(FLock);
      end;
    end;
  except
    on E: Exception do
    begin
      EnterCriticalSection(FLock);
      try
        if FStatistics.LastError = '' then
          FStatistics.LastError := E.ClassName + ': ' + E.Message;
      finally
        LeaveCriticalSection(FLock);
      end;
    end;
  end;
  Presenter.Free;
end;

end.
