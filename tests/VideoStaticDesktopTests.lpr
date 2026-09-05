program VideoStaticDesktopTests;

{$mode objfpc}{$H+}
{$interfaces com}

{ Behavioral probes for the static-desktop boundaries in 0.3.184.
  Assertions describe the desired result, so unresolved cases intentionally
  fail. This executable is separate from the normal acceptance suite.

  Production capture worker, change filter, backpressure gate, adaptive
  pipeline and recovery controller are exercised. Capture and encoding are
  deterministic substitutes: this does not test DXGI, H.264 or a driver. }

uses
  SysUtils, LetsAssistCaptureIntf, LetsAssistCaptureWorker,
  LetsAssistVideoEncoderIntf, LetsAssistVideoEncodingPipeline,
  LetsAssistVideoRecovery;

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
    Bytes: QWord;
    function ReadBytes: QWord;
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
    constructor Create;
    destructor Destroy; override;
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
    procedure Change(APixel: Byte);
  end;

var
  Passed, Failed: Integer;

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

function TPendingSource.ReadBytes: QWord;
begin
  Result := Bytes;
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
      FPending := False;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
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
    for Index := 1 to 20 do
      Fixture.Feed(1);
    Snapshot := Fixture.Probe.Snapshot;
    Check((Snapshot.Bitrate = 8000000) and (Snapshot.Frames > 1),
      'scheduled quality recovery refreshes the static image',
      Format('target requested 8000000, encoder target %d, inputs %d',
        [Snapshot.Bitrate, Snapshot.Frames]));
    Fixture.Filter.RequestRefreshFrame;
    Fixture.Feed(1);
    Snapshot := Fixture.Probe.Snapshot;
    Check((Snapshot.Bitrate = 8000000) and (Snapshot.Frames = 2),
      'explicit refresh applies the scheduled bitrate',
      'encoder accepts the new target when another input gets through');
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
  Requested: Boolean;
begin
  Recovery := TVideoRecoveryController.Create(6000, 10000, 3);
  try
    Recovery.Observe(1000, 1);
    Requested := Recovery.Observe(7000, 1);
    Check(not Requested, 'healthy static desktop does not request recovery',
      'unchanged decoded count at six seconds; request=' + BoolToStr(Requested, True));
    Recovery.Reset;
    Recovery.Observe(1000, 0);
    Check(Recovery.Observe(7000, 0), 'missing first frame still triggers recovery',
      'zero decoded frames at six seconds');
  finally
    Recovery.Free;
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
    TestFinalFrameAfterBackpressure;
    TestStaticRefinement;
    TestKeyFrameWithoutNewCapture;
    TestIdleWatchdog;
    TestControllerCanRecover;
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
