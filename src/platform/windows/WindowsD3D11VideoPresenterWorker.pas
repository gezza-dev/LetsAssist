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

implementation

uses
  D3D11DxgiMinimal,
  WindowsD3D11VideoPresenter;

const
  { A liveness bound, and nothing more. The frame-latency object is the
    display's own back-pressure: waiting for it means blitting only into a
    back buffer that is free, so the blit never blocks and never holds the
    D3D11 context that the DXVA decoder shares with it. That is what keeps a
    slow display from starving decoding.

    0.3.87 bounded this wait so a permanently silent object could not park the
    worker for good, which was right, but set the bound at 250 ms and then
    100 - short enough that presenting anyway became the normal path rather
    than the exception, and every such present blocked the blit. Five versions
    of pacing were then built on top to undo that damage, and the 0.3.97
    measurements show the premise was wrong throughout: only 35 waits expired
    in 167 seconds, one every five, yet the pacing held the session to 1414
    presents out of 3073 frames. Worse, timeouts kept arriving even with
    200 ms between presents, so they never measured our own overpressure at
    all - they are the Remote Desktop session's own retirement cadence, and no
    amount of slowing down changes it.

    One second is long enough that the object does the pacing, and short
    enough that a surface which has silently gone away still gets a present to
    recover on. }
  FRAME_LATENCY_WAIT_TIMEOUT_MS = 1000;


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
          { A whole second without the display retiring anything. Present
            regardless, so a surface that has silently gone away still gets a
            chance to come back. This one blit may block, which is the price
            of proving liveness and is rare by construction. }
          EnterCriticalSection(FLock);
          try
            Inc(FStatistics.FrameLatencyWaitTimeouts);
          finally
            LeaveCriticalSection(FLock);
          end;
        end
        else if WaitResult <> WAIT_OBJECT_0 + 1 then
          raise EWindowsD3D11VideoPresenter.CreateFmt(
            'DXGI frame-latency wait failed: %d', [WaitResult]);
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
