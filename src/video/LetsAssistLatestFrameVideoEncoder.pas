unit LetsAssistLatestFrameVideoEncoder;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  Classes,
  LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf,
  SysUtils;

type
  TLatestFrameVideoEncoderStatistics = record
    Generation: QWord;
    FramesQueued: QWord;
    FramesReplaced: QWord;
    FramesEncoded: QWord;
    { Cumulative counters survive an adaptive encoder reconfiguration. The
      per-worker counters above remain useful for diagnosing the current
      generation, while these totals keep rate telemetry monotonic. }
    CumulativeFramesEncoded: QWord;
    CumulativeFramesQueued: QWord;
    CumulativeFramesReplaced: QWord;
    GpuSurfaceFramesQueued: QWord;
    GpuSurfaceFramesReplaced: QWord;
    GpuSurfaceFramesEncoded: QWord;
    CumulativeGpuSurfaceFramesEncoded: QWord;
    CumulativeGpuSurfaceFramesQueued: QWord;
    CumulativeGpuSurfaceFramesReplaced: QWord;
    LastEncoderCallMilliseconds: QWord;
    { Sum of completed EncodeFrame call durations in this generation. Output
      pumping/idle waits are not charged to the moving-frame service cost. }
    EncoderCallMilliseconds: QWord;
    MaximumEncoderCallMilliseconds: QWord;
    LastQueueAgeMilliseconds: QWord;
    MaximumQueueAgeMilliseconds: QWord;
    LastEncoderCompletionTick: QWord;
    EncoderCallStartedTick: QWord;
    EncoderCallInProgress: Boolean;
    OutputPumpCalls: QWord;
    CumulativeNativeDroppedFrames: QWord;
    InputCompletionKnown: Boolean;
    LastCompletedInputTimestamp: QWord;
    LastError: string;
  end;

  TLatestFrameVideoEncoder = class;

  TLatestFrameVideoEncoderWorker = class(TThread)
  private
    FOwner: TLatestFrameVideoEncoder;
  protected
    procedure Execute; override;
  public
    constructor Create(AOwner: TLatestFrameVideoEncoder);
  end;

  { Keeps capture responsive when a platform encoder or driver temporarily
    blocks. At most one not-yet-submitted frame is retained; a newer desktop
    image replaces stale work that has not reached the encoder yet. }
  TLatestFrameVideoEncoder = class(TInterfacedObject, IVideoEncoder,
    IVideoEncoderKeyFrameControl, IVideoEncoderBitrateControl, IVideoEncoderRecoveryState, IVideoEncoderReplacement, IVideoEncoderInputCompletion, IVideoEncoderCodecState)
  private
    FConfiguration: TVideoEncoderConfiguration;
    FGeneration: QWord;
    FCumulativeNativeDroppedFrames: QWord;
    FCumulativeFramesEncoded: QWord;
    FCumulativeFramesQueued: QWord;
    FCumulativeFramesReplaced: QWord;
    FCumulativeGpuSurfaceFramesEncoded: QWord;
    FCumulativeGpuSurfaceFramesQueued: QWord;
    FCumulativeGpuSurfaceFramesReplaced: QWord;
    FConfigured: Boolean;
    FDrainRequested: Boolean;
    FDrained: Boolean;
    FEncoder: IVideoEncoder;
    FEncoderName: string;
    FFinishedEvent: PRTLEvent;
    FHasPendingFrame: Boolean;
    FLock: TRTLCriticalSection;
    FPacketSink: IEncodedVideoPacketSink;
    FPendingFrame: TCaptureFrame;
    FReadyEvent: PRTLEvent;
    FRecoveryFrame: TCaptureFrame;
    FKeepRecoveryFrame: Boolean;
    FStatistics: TLatestFrameVideoEncoderStatistics;
    FStopRequested: Boolean;
    FWakeEvent: PRTLEvent;
    FWorker: TLatestFrameVideoEncoderWorker;
    FWorkerReady: Boolean;
    procedure CheckWorkerError;
    procedure CopyFrame(const ASource: TCaptureFrame;
      out ADestination: TCaptureFrame);
    procedure FinishWorker(ADrain: Boolean;
      const APacketSink: IEncodedVideoPacketSink);
    procedure WorkerExecute;
  public
    constructor Create(const AEncoder: IVideoEncoder);
    destructor Destroy; override;
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    procedure ReplaceEncoder(const Encoder: IVideoEncoder);
    procedure ReleaseRecoveryFrame;
    function RetryRecoveryFrame: Boolean;
    function IsConfigured: Boolean;
    function RequestKeyFrame: Boolean;
    function QueryActiveCodec(out Codec:TVideoCodec):Boolean;
    function NeedsReconfiguration: Boolean;
    function QueryAppliedBitrate(out BitsPerSecond: Cardinal): Boolean;
    function SetTargetBitrate(ABitsPerSecond: Cardinal): Boolean;
    function QueryCompletedInput(out TimestampMilliseconds: QWord): Boolean;
    function Statistics: TLatestFrameVideoEncoderStatistics;
  end;

implementation

const
  WORKER_INITIALIZATION_TIMEOUT_MS = 10000;

constructor TLatestFrameVideoEncoderWorker.Create(
  AOwner: TLatestFrameVideoEncoder);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FOwner := AOwner;
end;

procedure TLatestFrameVideoEncoderWorker.Execute;
begin
  FOwner.WorkerExecute;
end;

constructor TLatestFrameVideoEncoder.Create(const AEncoder: IVideoEncoder);
begin
  inherited Create;
  if not Assigned(AEncoder) then
    raise EArgumentNilException.Create('Video encoder is required');
  InitCriticalSection(FLock);
  FEncoder := AEncoder;
  FEncoderName := AEncoder.EncoderName;
  FWakeEvent := RTLEventCreate;
  FReadyEvent := RTLEventCreate;
  FFinishedEvent := RTLEventCreate;
end;

destructor TLatestFrameVideoEncoder.Destroy;
begin
  try
    Reset;
  except
    { Destruction must not propagate a driver shutdown failure. }
  end;
  FPacketSink := nil;
  FEncoder := nil;
  ClearCaptureFrame(FPendingFrame);
  ClearCaptureFrame(FRecoveryFrame);
  if Assigned(FFinishedEvent) then
    RTLEventDestroy(FFinishedEvent);
  if Assigned(FReadyEvent) then
    RTLEventDestroy(FReadyEvent);
  if Assigned(FWakeEvent) then
    RTLEventDestroy(FWakeEvent);
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TLatestFrameVideoEncoder.EncoderName: string;
begin
  EnterCriticalSection(FLock);
  try
    Result := FEncoderName + ' through latest-frame worker';
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLatestFrameVideoEncoder.CheckWorkerError;
var
  ErrorText: string;
begin
  EnterCriticalSection(FLock);
  try
    ErrorText := FStatistics.LastError;
  finally
    LeaveCriticalSection(FLock);
  end;
  if ErrorText <> '' then
    raise EVideoEncoder.Create('Video encoder worker failed: ' + ErrorText);
end;

procedure TLatestFrameVideoEncoder.CopyFrame(const ASource: TCaptureFrame;
  out ADestination: TCaptureFrame);
begin
  ADestination := Default(TCaptureFrame);
  ADestination.Width := ASource.Width;
  ADestination.Height := ASource.Height;
  ADestination.Stride := ASource.Stride;
  ADestination.PixelFormat := ASource.PixelFormat;
  ADestination.TimestampMilliseconds := ASource.TimestampMilliseconds;
  ADestination.Pixels := Copy(ASource.Pixels, 0, Length(ASource.Pixels));
  ADestination.Surface := ASource.Surface;
end;

procedure TLatestFrameVideoEncoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  if FConfigured then
    Reset;
  EnterCriticalSection(FLock);
  try
    FConfiguration := AConfiguration;
    FConfigured := True;
    FDrained := False;
    FDrainRequested := False;
    FStopRequested := False;
    FWorkerReady := False;
    FKeepRecoveryFrame := True;
    ClearCaptureFrame(FRecoveryFrame);
    FStatistics := Default(TLatestFrameVideoEncoderStatistics);
    Inc(FGeneration);
    FStatistics.Generation := FGeneration;
  finally
    LeaveCriticalSection(FLock);
  end;
  RTLEventResetEvent(FReadyEvent);
  RTLEventResetEvent(FFinishedEvent);
  FWorker := TLatestFrameVideoEncoderWorker.Create(Self);
  FWorker.Start;
  RTLEventWaitFor(FReadyEvent, WORKER_INITIALIZATION_TIMEOUT_MS);
  EnterCriticalSection(FLock);
  try
    if not FWorkerReady and (FStatistics.LastError = '') then
      FStatistics.LastError := 'initialization timed out';
  finally
    LeaveCriticalSection(FLock);
  end;
  CheckWorkerError;
end;

procedure TLatestFrameVideoEncoder.EncodeFrame(const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
var
  FrameCopy: TCaptureFrame;
begin
  if not Assigned(APacketSink) then
    raise EArgumentNilException.Create('Encoded packet sink is required');
  if not FConfigured then
    raise EVideoEncoder.Create('Latest-frame video encoder is not configured');
  if FDrained then
    raise EVideoEncoder.Create('Latest-frame video encoder is already drained');
  CheckWorkerError;
  CopyFrame(AFrame, FrameCopy);
  EnterCriticalSection(FLock);
  try
    if FHasPendingFrame then
    begin
      if Assigned(FPendingFrame.Surface) then
        Inc(FStatistics.GpuSurfaceFramesReplaced);
      if Assigned(FPendingFrame.Surface) then
        Inc(FCumulativeGpuSurfaceFramesReplaced);
      ClearCaptureFrame(FPendingFrame);
      Inc(FStatistics.FramesReplaced);
      Inc(FCumulativeFramesReplaced);
    end;
    FPendingFrame := FrameCopy;
    FrameCopy := Default(TCaptureFrame);
    FHasPendingFrame := True;
    FPacketSink := APacketSink;
    Inc(FStatistics.FramesQueued);
    Inc(FCumulativeFramesQueued);
    if Assigned(AFrame.Surface) then
      Inc(FStatistics.GpuSurfaceFramesQueued);
    if Assigned(AFrame.Surface) then
      Inc(FCumulativeGpuSurfaceFramesQueued);
    if FKeepRecoveryFrame and (FRecoveryFrame.Width = 0) then
    begin
      CopyFrame(AFrame, FRecoveryFrame);
    end;
  finally
    LeaveCriticalSection(FLock);
    ClearCaptureFrame(FrameCopy);
  end;
  RTLEventSetEvent(FWakeEvent);
end;

procedure TLatestFrameVideoEncoder.ReplaceEncoder(const Encoder: IVideoEncoder);
begin
 if (FWorker<>nil) or FConfigured then raise EVideoEncoder.Create('Encoder replacement requires a joined worker');
 if Encoder=nil then raise EArgumentNilException.Create('Replacement encoder is required');
 FEncoder:=Encoder;
 EnterCriticalSection(FLock);
 try FEncoderName:=Encoder.EncoderName;finally LeaveCriticalSection(FLock);end;
end;
procedure TLatestFrameVideoEncoder.ReleaseRecoveryFrame;
begin
  EnterCriticalSection(FLock);
  try
    FKeepRecoveryFrame := False;
    ClearCaptureFrame(FRecoveryFrame);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLatestFrameVideoEncoder.RetryRecoveryFrame: Boolean;
var
  FrameCopy: TCaptureFrame;
begin
  FrameCopy := Default(TCaptureFrame);
  EnterCriticalSection(FLock);
  try
    Result := FConfigured and FKeepRecoveryFrame and
      (FRecoveryFrame.Width > 0) and (FRecoveryFrame.Height > 0) and
      ((Length(FRecoveryFrame.Pixels) > 0) or
      Assigned(FRecoveryFrame.Surface));
    if not Result then
      Exit;
    CopyFrame(FRecoveryFrame, FrameCopy);
    if FHasPendingFrame then
    begin
      if Assigned(FPendingFrame.Surface) then
        Inc(FStatistics.GpuSurfaceFramesReplaced);
      if Assigned(FPendingFrame.Surface) then
        Inc(FCumulativeGpuSurfaceFramesReplaced);
      ClearCaptureFrame(FPendingFrame);
      Inc(FStatistics.FramesReplaced);
      Inc(FCumulativeFramesReplaced);
    end;
    FPendingFrame := FrameCopy;
    FrameCopy := Default(TCaptureFrame);
    FPendingFrame.TimestampMilliseconds := GetTickCount64;
    FHasPendingFrame := True;
    Inc(FStatistics.FramesQueued);
    Inc(FCumulativeFramesQueued);
    if Assigned(FPendingFrame.Surface) then
      Inc(FStatistics.GpuSurfaceFramesQueued);
    if Assigned(FPendingFrame.Surface) then
      Inc(FCumulativeGpuSurfaceFramesQueued);
    FKeepRecoveryFrame := False;
    ClearCaptureFrame(FRecoveryFrame);
  finally
    LeaveCriticalSection(FLock);
    ClearCaptureFrame(FrameCopy);
  end;
  RTLEventSetEvent(FWakeEvent);
end;

procedure TLatestFrameVideoEncoder.FinishWorker(ADrain: Boolean;
  const APacketSink: IEncodedVideoPacketSink);
var
  Worker: TLatestFrameVideoEncoderWorker;
begin
  Worker := FWorker;
  if not Assigned(Worker) then
    Exit;
  EnterCriticalSection(FLock);
  try
    if ADrain then
    begin
      FDrainRequested := True;
      if Assigned(APacketSink) then
        FPacketSink := APacketSink;
    end
    else
    begin
      FStopRequested := True;
      if FHasPendingFrame then
      begin
        if Assigned(FPendingFrame.Surface) then
          Inc(FStatistics.GpuSurfaceFramesReplaced);
        if Assigned(FPendingFrame.Surface) then
          Inc(FCumulativeGpuSurfaceFramesReplaced);
        ClearCaptureFrame(FPendingFrame);
        FHasPendingFrame := False;
        Inc(FStatistics.FramesReplaced);
        Inc(FCumulativeFramesReplaced);
      end;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  RTLEventSetEvent(FWakeEvent);
  Worker.WaitFor;
  Worker.Free;
  FWorker := nil;
  CheckWorkerError;
end;

procedure TLatestFrameVideoEncoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
begin
  if FDrained then
    Exit;
  if not FConfigured then
    raise EVideoEncoder.Create('Latest-frame video encoder is not configured');
  if not Assigned(APacketSink) then
    raise EArgumentNilException.Create('Encoded packet sink is required');
  FinishWorker(True, APacketSink);
  FDrained := True;
end;

procedure TLatestFrameVideoEncoder.Reset;
var
  ErrorText: string;
begin
  ErrorText := '';
  try
    FinishWorker(False, nil);
  except
    on E: Exception do
      ErrorText := E.Message;
  end;
  EnterCriticalSection(FLock);
  try
    ClearCaptureFrame(FPendingFrame);
    ClearCaptureFrame(FRecoveryFrame);
    FHasPendingFrame := False;
    FPacketSink := nil;
    FConfiguration := Default(TVideoEncoderConfiguration);
    FConfigured := False;
    FDrained := False;
    FDrainRequested := False;
    FStopRequested := False;
    FWorkerReady := False;
    FKeepRecoveryFrame := False;
    FStatistics.LastError := '';
  finally
    LeaveCriticalSection(FLock);
  end;
  if ErrorText <> '' then
    raise EVideoEncoder.Create(ErrorText);
end;

function TLatestFrameVideoEncoder.IsConfigured: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FConfigured and FWorkerReady and
      (FStatistics.LastError = '');
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLatestFrameVideoEncoder.SetTargetBitrate(
  ABitsPerSecond: Cardinal): Boolean;
var
  Control: IVideoEncoderBitrateControl;
begin
  Result := Supports(FEncoder, IVideoEncoderBitrateControl, Control) and
    Control.SetTargetBitrate(ABitsPerSecond);
end;

function TLatestFrameVideoEncoder.RequestKeyFrame: Boolean;
var
  Control: IVideoEncoderKeyFrameControl;
begin
  Result := Supports(FEncoder, IVideoEncoderKeyFrameControl, Control) and
    Control.RequestKeyFrame;
end;

function TLatestFrameVideoEncoder.QueryCompletedInput(out TimestampMilliseconds: QWord): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics.InputCompletionKnown;
    TimestampMilliseconds := FStatistics.LastCompletedInputTimestamp;
  finally LeaveCriticalSection(FLock); end;
end;

function TLatestFrameVideoEncoder.Statistics:
  TLatestFrameVideoEncoderStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
    Result.CumulativeNativeDroppedFrames := FCumulativeNativeDroppedFrames;
    Result.CumulativeFramesEncoded := FCumulativeFramesEncoded;
    Result.CumulativeFramesQueued := FCumulativeFramesQueued;
    Result.CumulativeFramesReplaced := FCumulativeFramesReplaced;
    Result.CumulativeGpuSurfaceFramesEncoded :=
      FCumulativeGpuSurfaceFramesEncoded;
    Result.CumulativeGpuSurfaceFramesQueued :=
      FCumulativeGpuSurfaceFramesQueued;
    Result.CumulativeGpuSurfaceFramesReplaced :=
      FCumulativeGpuSurfaceFramesReplaced;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLatestFrameVideoEncoder.QueryActiveCodec(out Codec:TVideoCodec):Boolean;
var State:IVideoEncoderCodecState;
begin Result:=Supports(FEncoder,IVideoEncoderCodecState,State) and State.QueryActiveCodec(Codec);end;

function TLatestFrameVideoEncoder.NeedsReconfiguration: Boolean;
var Recovery: IVideoEncoderRecoveryState;
begin
  Result := Supports(FEncoder, IVideoEncoderRecoveryState, Recovery) and
    Recovery.NeedsReconfiguration;
end;

function TLatestFrameVideoEncoder.QueryAppliedBitrate(out BitsPerSecond: Cardinal): Boolean;
var Recovery: IVideoEncoderRecoveryState;
begin
  BitsPerSecond := 0;
  Result := Supports(FEncoder, IVideoEncoderRecoveryState, Recovery) and
    Recovery.QueryAppliedBitrate(BitsPerSecond);
end;

procedure WakeVideoOutput(Context: Pointer); cdecl;
begin
  RTLEventSetEvent(PRTLEvent(Context));
end;

procedure TLatestFrameVideoEncoder.WorkerExecute;
var
  DrainRequested: Boolean;
  Frame: TCaptureFrame;
  HasFrame: Boolean;
  PacketSink: IEncodedVideoPacketSink;
  QueueAge: QWord;
  WorkStarted: QWord;
  StopRequested: Boolean;
  OutputPump: IVideoEncoderOutputPump;
  WaitMilliseconds: Cardinal;
  OutputPending: Boolean;
  Notification: IVideoEncoderOutputNotification;
  NotifyActive: Boolean;
  DropStatistics: IVideoEncoderDropStatistics;
  LastDropped, Dropped: QWord;
  InputCompletion: IVideoEncoderInputCompletion;
  procedure CaptureInputCompletion;
  var Timestamp: QWord; Known: Boolean;
  begin
    if not Assigned(InputCompletion) then Exit;
    Known := InputCompletion.QueryCompletedInput(Timestamp);
    EnterCriticalSection(FLock);
    try
      FStatistics.InputCompletionKnown := Known;
      FStatistics.LastCompletedInputTimestamp := Timestamp;
    finally LeaveCriticalSection(FLock); end;
  end;

  procedure CaptureDropStatistics;
  begin
    if not Assigned(DropStatistics) then Exit;
    Dropped := DropStatistics.NativeDroppedFrames;
    EnterCriticalSection(FLock);
    try
      if Dropped >= LastDropped then
        Inc(FCumulativeNativeDroppedFrames, Dropped - LastDropped);
      LastDropped := Dropped;
    finally LeaveCriticalSection(FLock); end;
  end;
begin
  NotifyActive := False;
  Supports(FEncoder, IVideoEncoderOutputNotification, Notification);
  LastDropped := 0;
  Supports(FEncoder, IVideoEncoderDropStatistics, DropStatistics);
  Supports(FEncoder, IVideoEncoderInputCompletion, InputCompletion);
  Frame := Default(TCaptureFrame);

  WaitMilliseconds := 100; { Existing generic output-pump fallback. }

  Supports(FEncoder, IVideoEncoderOutputPump, OutputPump);
  try
    try
      FEncoder.Configure(FConfiguration);
      if Assigned(Notification) then
        NotifyActive := Notification.SetOutputNotification(@WakeVideoOutput,
          FWakeEvent);
      if NotifyActive then WaitMilliseconds := 34; { Bounded native idle feed; ready callbacks wake immediately. }
      EnterCriticalSection(FLock);
      try
        FEncoderName := FEncoder.EncoderName;
        FWorkerReady := True;
      finally
        LeaveCriticalSection(FLock);
      end;
      RTLEventSetEvent(FReadyEvent);
      repeat
        RTLEventWaitFor(FWakeEvent, WaitMilliseconds);
        RTLEventResetEvent(FWakeEvent);
        EnterCriticalSection(FLock);
        try
          StopRequested := FStopRequested;
          DrainRequested := FDrainRequested;
          PacketSink := FPacketSink;
          HasFrame := FHasPendingFrame and not StopRequested;
          if HasFrame then
          begin
            Frame := FPendingFrame;
            FPendingFrame := Default(TCaptureFrame);
            FHasPendingFrame := False;
            PacketSink := FPacketSink;
          end;
        finally
          LeaveCriticalSection(FLock);
        end;
        if StopRequested then
          Break;
        if NotifyActive and Assigned(OutputPump) and Assigned(PacketSink) then
          Notification.PumpReadyOutput(PacketSink); { Never feeds retained input. }
        if HasFrame then
        begin
          WorkStarted := GetTickCount64;
          EnterCriticalSection(FLock);
          try
            FStatistics.EncoderCallInProgress := True;
            FStatistics.EncoderCallStartedTick := WorkStarted;
          finally
            LeaveCriticalSection(FLock);
          end;
          if (Frame.TimestampMilliseconds > 0) and
            (Frame.TimestampMilliseconds <= WorkStarted) then
            QueueAge := WorkStarted - Frame.TimestampMilliseconds
          else
            QueueAge := 0;
          FEncoder.EncodeFrame(Frame, PacketSink);
          if Assigned(Frame.Surface) then
          begin
            EnterCriticalSection(FLock);
            try
              Inc(FStatistics.GpuSurfaceFramesEncoded);
              Inc(FCumulativeGpuSurfaceFramesEncoded);
            finally
              LeaveCriticalSection(FLock);
            end;
          end;
          ClearCaptureFrame(Frame);
          EnterCriticalSection(FLock);
          try
            FEncoderName := FEncoder.EncoderName;
            Inc(FStatistics.FramesEncoded);
            Inc(FCumulativeFramesEncoded);
            FStatistics.LastEncoderCallMilliseconds :=
              GetTickCount64 - WorkStarted;
            Inc(FStatistics.EncoderCallMilliseconds,
              FStatistics.LastEncoderCallMilliseconds);
            FStatistics.LastEncoderCompletionTick := GetTickCount64;
            FStatistics.EncoderCallInProgress := False;
            if FStatistics.LastEncoderCallMilliseconds >
              FStatistics.MaximumEncoderCallMilliseconds then
              FStatistics.MaximumEncoderCallMilliseconds :=
                FStatistics.LastEncoderCallMilliseconds;
            FStatistics.LastQueueAgeMilliseconds := QueueAge;
            if QueueAge > FStatistics.MaximumQueueAgeMilliseconds then
              FStatistics.MaximumQueueAgeMilliseconds := QueueAge;
          finally
            LeaveCriticalSection(FLock);
          end;
        end;
        if DrainRequested and not HasFrame then
        begin
          FEncoder.Drain(PacketSink);
          CaptureDropStatistics;
          Break;
        end;

        WaitMilliseconds := 100;
        if NotifyActive then WaitMilliseconds := 34;

        if Assigned(OutputPump) and Assigned(PacketSink) then
        begin
          OutputPending := OutputPump.PumpOutput(PacketSink);
          EnterCriticalSection(FLock);
          try
            Inc(FStatistics.OutputPumpCalls);
          finally
            LeaveCriticalSection(FLock);
          end;
          if OutputPending then WaitMilliseconds := 10;
        end;
        CaptureDropStatistics;
        CaptureInputCompletion;
      until False;
    except
      on E: Exception do
      begin
        EnterCriticalSection(FLock);
        try
          FStatistics.LastError := E.Message;
        finally
          LeaveCriticalSection(FLock);
        end;
        RTLEventSetEvent(FReadyEvent);
      end;
    end;
  finally
    ClearCaptureFrame(Frame);
    try
      try
        if Assigned(Notification) then
          Notification.SetOutputNotification(nil, nil);
      finally
        FEncoder.Reset;
      end;
    except
      on E: Exception do
      begin
        EnterCriticalSection(FLock);
        try
          if FStatistics.LastError = '' then
            FStatistics.LastError := 'shutdown failed: ' + E.Message;
        finally
          LeaveCriticalSection(FLock);
        end;
      end;
    end;
    EnterCriticalSection(FLock);
    try
      ClearCaptureFrame(FPendingFrame);
      FHasPendingFrame := False;
      FPacketSink := nil;
      FStatistics.EncoderCallInProgress := False;
    finally
      LeaveCriticalSection(FLock);
    end;
    RTLEventSetEvent(FFinishedEvent);
  end;
end;

end.
