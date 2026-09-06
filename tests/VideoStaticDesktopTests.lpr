program VideoStaticDesktopTests;

{$mode objfpc}{$H+}
{$interfaces com}

{ Behavioral tests for static-desktop delivery, watchdog and bounded refinement.

  Production capture worker, change filter, backpressure gate, adaptive
  pipeline and recovery controller are exercised. Capture and encoding are
  deterministic substitutes: this does not test DXGI, H.264 or a driver. }

uses
  SysUtils, LetsAssistCaptureIntf, LetsAssistCaptureWorker,
  LetsAssistVideoEncoderIntf, LetsAssistVideoEncodingPipeline,
  LetsAssistVideoRecovery, LetsAssistProtocol, LetsAssistStaticVideoRecovery;

type
  TProbeSnapshot = record
    Frames, KeyFrames, Bitrate: Cardinal;
    LastPixel: Byte;
  end;

  TProbeEncoder = class(TInterfacedObject, IVideoEncoder,
    IVideoEncoderKeyFrameControl, IVideoEncoderBitrateControl,
    IVideoEncoderConfigurationSink, IEncodedVideoPacketSink)
  private
    FLock: TRTLCriticalSection;
    FConfigured, FKeyFramePending: Boolean;
    FSnapshot: TProbeSnapshot;
  public
    constructor Create;
    destructor Destroy; override;
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
    function RequestKeyFrame: Boolean;
    function SetTargetBitrate(ABitsPerSecond: Cardinal): Boolean;
    procedure SendConfiguration(const AConfiguration: TVideoEncoderConfiguration);
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
    function Snapshot: TProbeSnapshot;
  end;

  TPendingSource = class
  private
    FLock: TRTLCriticalSection;
    FBytes: QWord;
    procedure SetBytes(AValue: QWord);
  public
    constructor Create;
    destructor Destroy; override;
    function ReadBytes: QWord;
    property Bytes: QWord read ReadBytes write SetBytes;
  end;

  TPipelineFixture = class
    Probe: TProbeEncoder;
    Encoder: IVideoEncoder;
    Packets: IEncodedVideoPacketSink;
    Configuration: IVideoEncoderConfigurationSink;
    Pipeline: TAdaptiveVideoEncodingPipeline;
    PipelineSink, PressureSink, FilterSink: ICaptureFrameSink;
    Pressure: TBackpressureVideoFrameSink;
    Filter: TDesktopChangeVideoFrameSink;
    Pending: TPendingSource;
    constructor Create;
    destructor Destroy; override;
    procedure Feed(APixel: Byte);
  end;

  { One frame per desktop change; otherwise CaptureFrame returns False.
    No synthetic repeated captures are fed to the filter in this scenario. }
  TChangeDrivenCapture = class(TInterfacedObject, IScreenCapture)
  private
    FLock: TRTLCriticalSection;
    FActive, FPending: Boolean;
    FPixel: Byte;
  public
    UseSurface: Boolean;
    constructor Create;
    destructor Destroy; override;
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
    procedure Change(APixel: Byte);
  end;

  TTrackedSurface = class(TInterfacedObject, ICaptureFrameSurface)
  public
    constructor Create;
    destructor Destroy; override;
    function BackendName: string;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;

  TStorageProbe = class(TInterfacedObject, ICaptureFrameSink,
    ICaptureFrameSinkLifecycle)
  public
    Frames: Integer;
    FailStopping: Boolean;
    RefreshDuringNextFrame: TDesktopChangeVideoFrameSink;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    procedure CaptureStarted;
    procedure CaptureStopping;
  end;

var
  Passed, Failed: Integer;
  LiveSurfaces, Materializations: Integer;

procedure Check(ACondition: Boolean; const AName, AObservation: string);
begin
  if ACondition then
  begin
    Inc(Passed);
    WriteLn('PASS ', AName, ': ', AObservation);
  end
  else
  begin
    Inc(Failed);
    WriteLn('FAIL ', AName, ': ', AObservation);
  end;
end;

function MakeFrame(APixel: Byte): TCaptureFrame;
begin
  Result := Default(TCaptureFrame);
  Result.Width := 16;
  Result.Height := 16;
  Result.Stride := 64;
  Result.PixelFormat := cpfBgra32;
  Result.TimestampMilliseconds := GetTickCount64;
  SetLength(Result.Pixels, 1024);
  FillChar(Result.Pixels[0], Length(Result.Pixels), APixel);
end;

constructor TProbeEncoder.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TProbeEncoder.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TProbeEncoder.EncoderName: string;
begin
  Result := 'Synthetic output recorder (no H.264 encoding)';
end;

procedure TProbeEncoder.Configure(const AConfiguration: TVideoEncoderConfiguration);
begin
  EnterCriticalSection(FLock);
  try
    FConfigured := True;
    FKeyFramePending := True;
    FSnapshot.Bitrate := AConfiguration.TargetBitrateBitsPerSecond;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TProbeEncoder.EncodeFrame(const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
begin
  EnterCriticalSection(FLock);
  try
    if not FConfigured then
      raise Exception.Create('Recorder is not configured');
    Inc(FSnapshot.Frames);
    FSnapshot.LastPixel := AFrame.Pixels[0];
    if FKeyFramePending then
      Inc(FSnapshot.KeyFrames);
    FKeyFramePending := False;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TProbeEncoder.Drain(const APacketSink: IEncodedVideoPacketSink);
begin
end;

procedure TProbeEncoder.Reset;
begin
  FConfigured := False;
end;

function TProbeEncoder.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

function TProbeEncoder.RequestKeyFrame: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    FKeyFramePending := True;
    Result := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TProbeEncoder.SetTargetBitrate(ABitsPerSecond: Cardinal): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    FSnapshot.Bitrate := ABitsPerSecond;
    Result := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TProbeEncoder.SendConfiguration(const AConfiguration: TVideoEncoderConfiguration);
begin
end;

procedure TProbeEncoder.ConsumePacket(const APacket: TEncodedVideoPacket);
begin
end;

function TProbeEncoder.Snapshot: TProbeSnapshot;
begin
  EnterCriticalSection(FLock);
  try
    Result := FSnapshot;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TPendingSource.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TPendingSource.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TPendingSource.SetBytes(AValue: QWord);
begin
  EnterCriticalSection(FLock);
  try
    FBytes := AValue;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TPendingSource.ReadBytes: QWord;
begin
  EnterCriticalSection(FLock);
  try
    Result := FBytes;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TPipelineFixture.Create;
begin
  inherited Create;
  Pending := TPendingSource.Create;
  Probe := TProbeEncoder.Create;
  Encoder := Probe;
  Packets := Probe;
  Configuration := Probe;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder, Configuration,
    Packets, 24, 2000000, 16, 16);
  PipelineSink := Pipeline;
  Pressure := TBackpressureVideoFrameSink.Create(PipelineSink,
    @Pending.ReadBytes, 100);
  PressureSink := Pressure;
  Filter := TDesktopChangeVideoFrameSink.Create(PressureSink, 0, 24, 10);
  FilterSink := Filter;
end;

destructor TPipelineFixture.Destroy;
begin
  FilterSink := nil;
  PressureSink := nil;
  PipelineSink := nil;
  Configuration := nil;
  Packets := nil;
  Encoder := nil;
  Pending.Free;
  inherited Destroy;
end;

procedure TPipelineFixture.Feed(APixel: Byte);
var
  Frame: TCaptureFrame;
begin
  Frame := MakeFrame(APixel);
  try
    FilterSink.ConsumeFrame(Frame);
  finally
    ClearCaptureFrame(Frame);
  end;
end;

constructor TChangeDrivenCapture.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  Change(1);
end;

destructor TChangeDrivenCapture.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TChangeDrivenCapture.BackendName: string;
begin
  Result := 'Synthetic change-driven capture';
end;

procedure TChangeDrivenCapture.Start;
begin
  FActive := True;
end;

procedure TChangeDrivenCapture.Stop;
begin
  FActive := False;
end;

function TChangeDrivenCapture.IsActive: Boolean;
begin
  Result := FActive;
end;

procedure TChangeDrivenCapture.Change(APixel: Byte);
begin
  EnterCriticalSection(FLock);
  try
    FPending := True;
    FPixel := APixel;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TChangeDrivenCapture.CaptureFrame(out AFrame: TCaptureFrame): Boolean;
begin
  AFrame := Default(TCaptureFrame);
  EnterCriticalSection(FLock);
  try
    Result := FActive and FPending;
    if Result then
    begin
      AFrame := MakeFrame(FPixel);
      if UseSurface then
      begin
        AFrame.Pixels := nil;
        AFrame.Surface := TTrackedSurface.Create;
      end;
      FPending := False;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TTrackedSurface.Create;
begin
  inherited Create;
  Inc(LiveSurfaces);
end;

destructor TTrackedSurface.Destroy;
begin
  Dec(LiveSurfaces);
  inherited Destroy;
end;

function TTrackedSurface.BackendName: string;
begin
  Result := 'Tracked immutable test surface';
end;

procedure TTrackedSurface.Materialize(out APixels: TBytes; out AStride: Cardinal);
begin
  APixels := nil;
  AStride := 0;
  Inc(Materializations);
  raise Exception.Create('Retaining or refreshing a GPU surface must not read it back');
end;

procedure TStorageProbe.ConsumeFrame(const AFrame: TCaptureFrame);
var
  Filter: TDesktopChangeVideoFrameSink;
begin
  if not CaptureFrameHasStorage(AFrame) then
    raise Exception.Create('Output frame has no storage');
  Inc(Frames);
  Filter := RefreshDuringNextFrame;
  RefreshDuringNextFrame := nil;
  if Assigned(Filter) then
    Filter.RequestRefreshFrame;
end;

procedure TStorageProbe.CaptureStarted;
begin
end;

procedure TStorageProbe.CaptureStopping;
begin
  if FailStopping then
    raise Exception.Create('Synthetic drain failure');
end;

procedure TestFinalFrameAfterBackpressure;
var
  Fixture: TPipelineFixture;
  Index: Integer;
  Snapshot: TProbeSnapshot;
begin
  Fixture := TPipelineFixture.Create;
  try
    Fixture.Feed(1);
    Fixture.Feed(1);
    Check(Fixture.Probe.Snapshot.Frames = 1, 'identical frames are suppressed',
      'two identical captures, one encoder input');
    Fixture.Pending.Bytes := 101;
    Fixture.Feed(2);
    if Fixture.Pressure.Statistics.FramesDropped <> 1 then
      raise Exception.Create('Backpressure scenario was not established');
    Fixture.Pending.Bytes := 0;
    for Index := 1 to 20 do
      Fixture.Feed(2);
    Snapshot := Fixture.Probe.Snapshot;
    Check(Snapshot.LastPixel = 2, 'last changed frame survives a drained queue',
      Format('expected pixel 2, observed %d after 20 repeated captures',
        [Snapshot.LastPixel]));
    Fixture.Filter.RequestRefreshFrame;
    Fixture.Feed(2);
    Check(Fixture.Probe.Snapshot.LastPixel = 2, 'explicit refresh repairs repeated-capture path',
      'same pixels reach the encoder once the change filter is bypassed');
  finally
    Fixture.Free;
  end;
end;

procedure TestDeferredDelivery;
var
  Fixture: TPipelineFixture;
  Index: Integer;
  Snapshot: TProbeSnapshot;
begin
  Fixture := TPipelineFixture.Create;
  try
    Fixture.Filter.RequestRefreshFrame;
    Fixture.Filter.CaptureUnavailable;
    Check(Fixture.Probe.Snapshot.Frames = 0, 'refresh before first capture waits',
      'no uninitialized image submitted');
    Fixture.Feed(1);
    Fixture.Pending.Bytes := 101;
    for Index := 2 to 80 do
      Fixture.Feed(Index);
    Fixture.Pipeline.RequestKeyFrame;
    for Index := 1 to 20 do
    begin
      Fixture.Filter.RequestRefreshFrame;
      Fixture.Filter.CaptureUnavailable;
    end;
    Check(Fixture.Probe.Snapshot.Frames = 1, 'refresh respects sustained backpressure',
      'new captures and repeated requests do not bypass admission');
    Fixture.Pending.Bytes := 0;
    Fixture.Filter.CaptureUnavailable;
    Snapshot := Fixture.Probe.Snapshot;
    Check((Snapshot.Frames = 2) and (Snapshot.LastPixel = 80) and
      (Snapshot.KeyFrames = 2), 'idle retry delivers only the latest owned CPU image',
      '79 replaced images, source buffers erased after each capture, one key frame');
    for Index := 1 to 20 do
      Fixture.Filter.CaptureUnavailable;
    Check(Fixture.Probe.Snapshot.Frames = 2, 'completed retry returns to silence',
      'no further captures or encoding without a change or request');
    Fixture.Pending.Bytes := 101;
    Fixture.Filter.RequestRefreshFrame;
    Fixture.Filter.CaptureUnavailable;
    Fixture.Pending.Bytes := 0;
    Fixture.Filter.CaptureUnavailable;
    Check(Fixture.Probe.Snapshot.Frames = 3, 'refresh of an admitted image survives rejection',
      'request is retried even without a pending desktop change');
  finally
    Fixture.Free;
  end;
end;

procedure TestSurfaceRetention;
var
  Output: TStorageProbe;
  Sink, GateSink, FilterSink: ICaptureFrameSink;
  Gate: TBackpressureVideoFrameSink;
  Filter: TDesktopChangeVideoFrameSink;
  Pending: TPendingSource;
  Frame: TCaptureFrame;
  Index: Integer;
  Bounded: Boolean;
begin
  Pending := TPendingSource.Create;
  Output := TStorageProbe.Create;
  Sink := Output;
  Gate := TBackpressureVideoFrameSink.Create(Sink, @Pending.ReadBytes, 100);
  GateSink := Gate;
  Filter := TDesktopChangeVideoFrameSink.Create(GateSink, 0);
  FilterSink := Filter;
  Frame := Default(TCaptureFrame);
  try
    Pending.Bytes := 101;
    Bounded := True;
    for Index := 1 to 80 do
    begin
      Frame.Width := 16;
      Frame.Height := 16;
      Frame.Stride := 64;
      Frame.Surface := TTrackedSurface.Create;
      Filter.ConsumeFrame(Frame);
      ClearCaptureFrame(Frame);
      Bounded := Bounded and (LiveSurfaces = 1);
    end;
    Check(Bounded and (Output.Frames = 0), 'GPU retention stays bounded',
      'one snapshot retained after each of 80 rejected captures');
    Pending.Bytes := 0;
    Filter.CaptureUnavailable;
    Filter.RequestRefreshFrame;
    Output.RefreshDuringNextFrame := Filter;
    Filter.CaptureUnavailable;
    Filter.CaptureUnavailable;
    Filter.CaptureUnavailable;
    Check((Output.Frames = 3) and (Materializations = 0) and (LiveSurfaces = 1),
      'GPU refresh preserves a request arriving during submission',
      'three submissions, one surface, no GPU readback');
    Filter.RequestRefreshFrame;
    Filter.CaptureStopping;
    Filter.CaptureUnavailable;
    Check((LiveSurfaces = 0) and (Output.Frames = 3), 'stop discards storage and refresh',
      'filter remains alive without retaining or replaying the old session');
    Filter.CaptureStarted;
    Frame := MakeFrame(9);
    Filter.ConsumeFrame(Frame);
    Check(Output.Frames = 4, 'new capture after restart is admitted',
      'the previous session does not suppress the first image');
    Frame.Pixels := nil;
    Frame.Surface := TTrackedSurface.Create;
    Pending.Bytes := 101;
    Filter.ConsumeFrame(Frame);
    ClearCaptureFrame(Frame);
    FilterSink := nil;
    Check(LiveSurfaces = 0, 'destruction releases a pending GPU snapshot',
      'cleanup also works without a lifecycle notification');
  finally
    ClearCaptureFrame(Frame);
    FilterSink := nil;
    GateSink := nil;
    Sink := nil;
    Pending.Free;
  end;
end;

procedure TestStaticRefinement;
var
  Fixture: TPipelineFixture;
  Index: Integer;
  Snapshot: TProbeSnapshot;
begin
  Fixture := TPipelineFixture.Create;
  try
    Fixture.Feed(1);
    Fixture.Pipeline.RequestTargetBitrate(8000000);
    Fixture.Filter.RequestQualityRefresh;
    for Index := 1 to 20 do
      Fixture.Feed(1);
    Snapshot := Fixture.Probe.Snapshot;
    Check((Snapshot.Bitrate = 8000000) and (Snapshot.Frames = 2),
      'scheduled quality recovery refreshes the static image',
      Format('target requested 8000000, encoder target %d, inputs %d',
        [Snapshot.Bitrate, Snapshot.Frames]));
    for Index := 1 to 2 do begin Sleep(260); Fixture.Filter.CaptureUnavailable; end;
    Snapshot := Fixture.Probe.Snapshot;
    Check((Snapshot.Bitrate = 8000000) and (Snapshot.Frames = 4) and
      (Fixture.Filter.Statistics.QualityRefreshFrames = 3),
      'quality recovery finishes after three spaced inputs', 'no new desktop capture needed');
    for Index := 1 to 20 do Fixture.Filter.CaptureUnavailable;
    Check(Fixture.Probe.Snapshot.Frames = 4, 'refinement does not become periodic', 'bounded work');
    Fixture.Filter.RequestQualityRefresh;
    Fixture.Feed(2);
    Sleep(260); Fixture.Filter.CaptureUnavailable;
    Check((Fixture.Probe.Snapshot.Frames = 5) and
      (Fixture.Filter.Statistics.QualityRefreshRemaining = 0),
      'new movement cancels refinement', 'latest changed image takes priority');
    Fixture.Filter.RequestQualityRefresh;
    Fixture.Filter.RequestRefreshFrame;
    Fixture.Filter.CaptureUnavailable;
    Check((Fixture.Filter.Statistics.QualityRefreshRemaining = 0) and
      (Fixture.Probe.Snapshot.Frames = 6), 'recovery refresh supersedes refinement', 'no extra train');
    Fixture.Pending.Bytes := 101;
    Fixture.Filter.RequestQualityRefresh;
    Fixture.Filter.CaptureUnavailable;
    Check((Fixture.Filter.Statistics.QualityRefreshRemaining = 3) and
      (Fixture.Probe.Snapshot.Frames = 6), 'backpressure defers refinement', 'no dropped attempt counted as delivered');
    Fixture.Pending.Bytes := 0;
    Fixture.Filter.CaptureUnavailable;
    Check(Fixture.Probe.Snapshot.Frames = 7, 'refinement resumes after queue drains', 'one admitted input');
    Fixture.Filter.SetExternalCongestionLevel(vclSevere);
    Sleep(260); Fixture.Filter.CaptureUnavailable;
    Check(Fixture.Probe.Snapshot.Frames = 7, 'external pressure blocks optional work', 'no extra frame');
    Sleep(5100); Fixture.Filter.CaptureUnavailable;
    Check((Fixture.Filter.Statistics.QualityRefreshRemaining = 0) and
      (Fixture.Probe.Snapshot.Frames = 7), 'blocked refinement expires', 'five-second maximum window');
    Fixture.Filter.RequestQualityRefresh;
    Fixture.Filter.ReleaseCaptureFrames;
    Fixture.Filter.CaptureUnavailable;
    Check(Fixture.Filter.Statistics.QualityRefreshRemaining = 0,
      'teardown clears quality work', 'no retained old-session refresh');
  finally
    Fixture.Free;
  end;
end;

procedure WaitForCaptureCalls(AWorker: TCaptureWorker; ACount: QWord);
var
  Deadline: QWord;
  Statistics: TCaptureWorkerStatistics;
begin
  Deadline := GetTickCount64 + 3000;
  repeat
    Statistics := AWorker.Statistics;
    if Statistics.State = cwsFailed then
      raise Exception.Create(Statistics.LastError);
    if Statistics.CaptureCalls >= ACount then
      Exit;
    Sleep(10);
  until GetTickCount64 >= Deadline;
  raise Exception.Create('Capture worker did not make progress');
end;

procedure TestKeyFrameWithoutNewCapture;
var
  Fixture: TPipelineFixture;
  Capture: TChangeDrivenCapture;
  Backend: IScreenCapture;
  Worker: TCaptureWorker;
  Before, After: TProbeSnapshot;
  Calls: QWord;
begin
  Fixture := TPipelineFixture.Create;
  Capture := TChangeDrivenCapture.Create;
  Backend := Capture;
  Worker := TCaptureWorker.Create(Backend, Fixture.FilterSink, 24);
  try
    Worker.StartCapture;
    WaitForCaptureCalls(Worker, 8);
    Before := Fixture.Probe.Snapshot;
    if (Before.Frames <> 1) or (Before.KeyFrames <> 1) then
      raise Exception.Create('Static capture scenario was not established');
    Fixture.Pipeline.RequestKeyFrame;
    Fixture.Filter.RequestRefreshFrame;
    Calls := Worker.Statistics.CaptureCalls;
    WaitForCaptureCalls(Worker, Calls + 8);
    After := Fixture.Probe.Snapshot;
    Check(After.KeyFrames > Before.KeyFrames,
      'key-frame request completes without another desktop change',
      Format('%d key frames before and %d after eight capture polls',
        [Before.KeyFrames, After.KeyFrames]));
    Capture.Change(2);
    Calls := Worker.Statistics.CaptureCalls;
    WaitForCaptureCalls(Worker, Calls + 3);
    After := Fixture.Probe.Snapshot;
    Check((After.KeyFrames = Before.KeyFrames + 1) and (After.LastPixel = 2),
      'pending key frame completes when the desktop changes',
      Format('key frames %d, last pixel %d', [After.KeyFrames, After.LastPixel]));
  finally
    Worker.StopAndWait;
    Worker.Free;
    Backend := nil;
    Fixture.Free;
  end;
end;

procedure TestIdleWatchdog;
var
  Recovery: TVideoRecoveryController;
  Activity: TVideoSenderActivity;
  Tick: QWord;
  Requested: Boolean;
begin
  Recovery := TVideoRecoveryController.Create(6000, 10000, 3);
  try
    Activity := Default(TVideoSenderActivity);
    Activity.Idle := True;
    Activity.LastFrameTimestampMilliseconds := 900000;
    Recovery.Observe(1000, 1, 900000);
    Requested := False;
    for Tick := 2 to 61 do
    begin
      Recovery.NoteSenderActivity(Activity, Tick * 1000);
      Requested := Recovery.Observe(Tick * 1000, 1, 900000) or Requested;
    end;
    Check(not Requested, 'healthy static desktop does not request recovery',
      'sixty seconds with fresh idle reports and the final image decoded');
    Check(Recovery.Statistics.HealthyIdleObservations = 60,
      'healthy silence is observable', 'sixty verified idle observations');
    Check(not Recovery.Observe(64000, 1, 900000),
      'idle evidence remains valid at lease boundary', 'three-second lease');
    Check(not Recovery.Observe(69999, 1, 900000),
      'expired activity retains stall grace period', 'no premature recovery');
    Check(Recovery.Observe(70000, 1, 900000),
      'missing activity eventually triggers recovery', 'six seconds after last verified idle');
    Check(not Recovery.Observe(79999, 1, 900000),
      'activity expiry respects cooldown', 'no repeated refresh storm');
    Check(Recovery.Observe(80000, 1, 900000) and
      Recovery.Observe(90000, 1, 900000) and
      not Recovery.Observe(100000, 1, 900000),
      'idle expiry retries remain bounded', 'three attempts maximum');
    Recovery.Reset;
    Recovery.Observe(1000, 0);
    Recovery.NoteSenderActivity(Activity, 7000);
    Check(Recovery.Observe(7000, 0), 'missing first frame still triggers recovery',
      'idle report cannot certify an undecoded first image');
    Recovery.Reset;
    Recovery.Observe(1000, 1, 899999);
    Recovery.NoteSenderActivity(Activity, 7000);
    Check(Recovery.Observe(7000, 1, 899999),
      'undecoded final frame triggers recovery', 'control report can overtake video');
    Check(not Recovery.Observe(7100, 2, 900000),
      'decoded final frame restores progress', 'late output is accepted');
    Check(not Recovery.Observe(7200, 2, 900000) and Recovery.Statistics.HealthyIdle,
      'idle can resume after delayed decoding', 'no packet-count equality assumption');
    Recovery.Reset;
    Recovery.Observe(1000, 1, 900000);
    Activity.Idle := False;
    Recovery.NoteSenderActivity(Activity, 7000);
    Check(Recovery.Observe(7000, 1, 900000),
      'active sender with stopped decoding triggers recovery', 'fresh activity is not decoded progress');
    Recovery.Reset;
    Recovery.Observe(1000, 1, 900000);
    Check(Recovery.Observe(7000, 1, 900000),
      'legacy peer retains recovery', 'no negotiated activity report');
    Recovery.Reset;
    Activity.Idle := True;
    Recovery.Observe(1000, 1, 900000);
    Recovery.NoteSenderActivity(Activity, 8000);
    Check(Recovery.Observe(7000, 1, 900000),
      'future receive tick is not fresh evidence', 'clock discontinuity stays conservative');
    Recovery.Reset;
    Check((Recovery.Statistics.SenderActivityReports = 0) and
      (Recovery.Statistics.HealthyIdleObservations = 0),
      'new session discards old idle evidence', 'reset clears report state');
  finally
    Recovery.Free;
  end;
end;

procedure TestSenderIdleCertification;
var
  Capture: TCaptureWorkerStatistics;
  Change: TVideoChangeStatistics;
  Encoding: TVideoEncodingStatistics;
  Activity: TVideoSenderActivity;

  function IsIdle: Boolean;
  begin
    Activity := BuildVideoSenderActivity(10000, Capture, Change, Encoding, 0);
    Result := Activity.Idle;
  end;

begin
  Capture := Default(TCaptureWorkerStatistics);
  Change := Default(TVideoChangeStatistics);
  Encoding := Default(TVideoEncodingStatistics);
  Capture.State := cwsRunning;
  Capture.LastCompletedIterationTick := 9900;
  Change.FramesForwarded := 1;
  Change.LastChangedTick := 8000;
  Encoding.LastFrameTimestampMilliseconds := 8000;
  Encoding.LastPacketTimestampMilliseconds := 8000;
  Check(IsIdle, 'completed static pipeline certifies idle', 'live capture and encoded final image');
  Capture.LastCompletedIterationTick := 7999;
  Check(not IsIdle, 'hung capture cannot certify idle', 'capture loop evidence expires');
  Capture.LastCompletedIterationTick := 9900;
  Capture.State := cwsRecovering;
  Check(not IsIdle, 'recovering capture cannot certify idle', 'only running capture is healthy');
  Capture.State := cwsRunning;
  Change.DeliveryPending := True;
  Check(not IsIdle, 'deferred frame cannot certify idle', 'backpressure or refresh still pending');
  Change.DeliveryPending := False;
  Change.LastChangedTick := 9500;
  Check(not IsIdle, 'recent motion cannot certify idle', 'one quiet second required');
  Change.LastChangedTick := 8000;
  Encoding.LastPacketTimestampMilliseconds := 7999;
  Check(not IsIdle, 'encoder without final output cannot certify idle', 'submitted timestamp ahead of output');
  Encoding.LastPacketTimestampMilliseconds := 8000;
  Activity := BuildVideoSenderActivity(10000, Capture, Change, Encoding, 1);
  Check(not Activity.Idle, 'transport backlog cannot certify idle', 'even one pending byte is outstanding');
  Encoding.LastFrameTimestampMilliseconds := 0;
  Check(not IsIdle, 'startup cannot certify idle', 'first image required');
end;

procedure TestWorkerDeferredDelivery;
var
  Fixture: TPipelineFixture;
  Capture: TChangeDrivenCapture;
  Backend: IScreenCapture;
  Worker: TCaptureWorker;
  Calls: QWord;
begin
  Fixture := TPipelineFixture.Create;
  Capture := TChangeDrivenCapture.Create;
  Backend := Capture;
  Worker := TCaptureWorker.Create(Backend, Fixture.FilterSink, 24);
  try
    Fixture.Pending.Bytes := 101;
    Worker.StartCapture;
    WaitForCaptureCalls(Worker, 8);
    Check(Fixture.Probe.Snapshot.Frames = 0, 'worker defers a congested first capture',
      'backend emits just once');
    Check(Fixture.Filter.Statistics.DeliveryPending,
      'change filter exposes deferred delivery to watchdog', 'congested image remains outstanding');
    Fixture.Pending.Bytes := 0;
    Calls := Worker.Statistics.CaptureCalls;
    WaitForCaptureCalls(Worker, Calls + 8);
    Check((Fixture.Probe.Snapshot.Frames = 1) and
      (Fixture.Probe.Snapshot.LastPixel = 1), 'worker retries after an empty capture',
      'one encoded image after queue drain without another desktop change');
    Check(not Fixture.Filter.Statistics.DeliveryPending and
      (Worker.Statistics.LastCompletedIterationTick > 0),
      'empty capture iterations retain health evidence', 'completed delivery and live capture loop');
  finally
    Worker.StopAndWait;
    Worker.Free;
    Backend := nil;
    Fixture.Free;
  end;
end;

procedure TestWorkerSurfaceCleanup;
var
  Capture: TChangeDrivenCapture;
  Backend: IScreenCapture;
  Worker: TCaptureWorker;
  Output: TStorageProbe;
  Sink, FilterSink: ICaptureFrameSink;
  Filter: TDesktopChangeVideoFrameSink;
  Mode: Integer;
begin
  for Mode := 0 to 2 do
  begin
    Output := TStorageProbe.Create;
    Output.FailStopping := Mode = 2;
    Sink := Output;
    Filter := TDesktopChangeVideoFrameSink.Create(Sink, 0, 24, 10);
    FilterSink := Filter;
    Capture := TChangeDrivenCapture.Create;
    Capture.UseSurface := True;
    Backend := Capture;
    Worker := TCaptureWorker.Create(Backend, FilterSink, 24);
    try
      Worker.StartCapture;
      WaitForCaptureCalls(Worker, 8);
      Filter.RequestRefreshFrame;
      Worker.StopAndWait(Mode <> 0);
      Check(LiveSurfaces = 0, 'worker stop releases GPU storage',
        Format('mode %d: abrupt / graceful / drain failure; filter still alive', [Mode]));
      if Mode = 2 then
        Check(Worker.Statistics.State = cwsFailed, 'drain failure remains visible',
          Worker.Statistics.LastError);
    finally
      Worker.Free;
      Backend := nil;
      FilterSink := nil;
      Sink := nil;
    end;
  end;
end;

procedure TestControllerCanRecover;
var
  Controller: TVideoBitrateAdaptationController;
  Bitrate, Index: Cardinal;
begin
  Controller := TVideoBitrateAdaptationController.Create(8000000);
  try
    Controller.ObserveAt(vclSevere, 0, False, 1000, Bitrate);
    if Bitrate <> 6000000 then
      raise Exception.Create('Initial bitrate reduction did not occur');
    for Index := 1 to 6 do
      Controller.ObserveAt(vclClear, 0, True, 1000 + Index * 5000, Bitrate);
    Check(Bitrate > 6000000, 'controller recovers when its caller permits recovery',
      Format('target after six healthy samples: %d', [Bitrate]));
  finally
    Controller.Free;
  end;
end;

begin
  try
    if (ParamCount > 1) or ((ParamCount = 1) and
      (ParamStr(1) <> '--delivery-only') and
      (ParamStr(1) <> '--watchdog-only')) then
      raise Exception.Create('Usage: VideoStaticDesktopTests [--delivery-only|--watchdog-only]');
    if ParamStr(1) <> '--watchdog-only' then
    begin
      TestFinalFrameAfterBackpressure;
      TestDeferredDelivery;
      TestSurfaceRetention;
      TestKeyFrameWithoutNewCapture;
      TestWorkerDeferredDelivery;
      TestWorkerSurfaceCleanup;
    end;
    if ParamStr(1) <> '--delivery-only' then
    begin
      TestIdleWatchdog;
      TestSenderIdleCertification;
    end;
    if ParamCount = 0 then
    begin
      TestStaticRefinement;
      TestControllerCanRecover;
    end;
    WriteLn(Format('Static desktop behavioral probes: %d passed, %d failed',
      [Passed, Failed]));
    if Failed > 0 then
      Halt(1);
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'HARNESS ERROR ', E.ClassName, ': ', E.Message);
      Halt(2);
    end;
  end;
end.
