program VideoAsyncOutputTests;
{$mode objfpc}{$H+}
{$interfaces com}
uses SysUtils, Windows, LetsAssistCaptureIntf, LetsAssistCaptureWorker,
  LetsAssistVideoEncoderIntf, LetsAssistVideoDecoderIntf,
  LetsAssistLatestFrameVideoEncoder, LetsAssistFallbackVideoEncoder,
  LetsAssistVideoEncodingPipeline, LetsAssistVideoSenderPressure,
  LetsAssistVideoRecovery, LetsAssistVideoProtocol, LetsAssistProtocol,
  WindowsMediaFoundationHardwareH264Encoder, WindowsMediaFoundationH264Encoder,
  WindowsMediaFoundationH264Decoder, WindowsScreenCaptureFactory;

type
  TPackets = class(TInterfacedObject, IEncodedVideoPacketSink)
  private
    Lock: TRTLCriticalSection;
    Last: TEncodedVideoPacket;
    Count: Integer;
  public
    Ready: PRTLEvent;
    constructor Create;
    destructor Destroy; override;
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
    function WaitForPacket(ATimestamp: QWord; ATimeout: Cardinal): Boolean;
    function Snapshot: TEncodedVideoPacket;
  end;
  TDelayedOutput = class(TInterfacedObject, IVideoEncoder, IVideoEncoderOutputPump)
  public
    Owner: DWORD;
    Encodes, Pumps, Drains: Integer;
    Configured, Pending, FailPump: Boolean;
    Due, Timestamp: QWord;
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame; const ASink: IEncodedVideoPacketSink);
    function PumpOutput(const ASink: IEncodedVideoPacketSink): Boolean;
    procedure Drain(const ASink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;
  TDecoded = class(TInterfacedObject, IDecodedVideoFrameSink)
    Timestamp: QWord;
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
  end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then raise Exception.Create(AMessage);
end;
constructor TPackets.Create;
begin
  inherited Create; InitCriticalSection(Lock); Ready := RTLEventCreate;
end;
destructor TPackets.Destroy;
begin
  RTLEventDestroy(Ready); DoneCriticalSection(Lock); inherited Destroy;
end;
procedure TPackets.ConsumePacket(const APacket: TEncodedVideoPacket);
begin
  if vpfEndOfStream in APacket.Flags then Exit;
  EnterCriticalSection(Lock);
  try Last := APacket; Last.Data := Copy(APacket.Data,0,Length(APacket.Data)); Inc(Count);
  finally LeaveCriticalSection(Lock); end;
  RTLEventSetEvent(Ready);
end;
function TPackets.Snapshot: TEncodedVideoPacket;
begin
  EnterCriticalSection(Lock);
  try Result := Last; finally LeaveCriticalSection(Lock); end;
end;
function TPackets.WaitForPacket(ATimestamp: QWord; ATimeout: Cardinal): Boolean;
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + ATimeout;
  repeat
    if Snapshot.TimestampMilliseconds = ATimestamp then Exit(True);
    RTLEventWaitFor(Ready, 10); RTLEventResetEvent(Ready);
  until GetTickCount64 >= Deadline;
  Result := Snapshot.TimestampMilliseconds = ATimestamp;
end;
function TDelayedOutput.EncoderName: string;
begin Result := 'Delayed output test'; end;
procedure TDelayedOutput.Configure(const AConfiguration: TVideoEncoderConfiguration);
begin Owner := GetCurrentThreadId; Configured := True; end;
procedure TDelayedOutput.EncodeFrame(const AFrame: TCaptureFrame; const ASink: IEncodedVideoPacketSink);
begin
  Check(GetCurrentThreadId = Owner, 'Input escaped owner thread');
  Inc(Encodes); Pending := True; Timestamp := AFrame.TimestampMilliseconds;
  Due := GetTickCount64 + 40;
end;
function TDelayedOutput.PumpOutput(const ASink: IEncodedVideoPacketSink): Boolean;
var Packet: TEncodedVideoPacket;
begin
  Check(GetCurrentThreadId = Owner, 'Output escaped owner thread');
  Inc(Pumps);
  if FailPump then raise EVideoEncoder.Create('Injected delayed output failure');
  if Pending and (GetTickCount64 >= Due) then
  begin
    Packet := Default(TEncodedVideoPacket);
    Packet.TimestampMilliseconds := Timestamp;
    Packet.Data := TBytes.Create(1,2,3);
    Pending := False;
    ASink.ConsumePacket(Packet);
  end;
  Result := Pending;
end;
procedure TDelayedOutput.Drain(const ASink: IEncodedVideoPacketSink);
begin Inc(Drains); Check(GetCurrentThreadId = Owner, 'Drain escaped owner thread'); end;
procedure TDelayedOutput.Reset;
begin
  if Configured then Check(GetCurrentThreadId = Owner, 'Reset escaped owner thread');
  Configured := False; Pending := False;
end;
function TDelayedOutput.IsConfigured: Boolean;
begin Result := Configured; end;
procedure TDecoded.ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
begin Timestamp := AFrame.TimestampMilliseconds; end;

function MakeFrame: TCaptureFrame;
begin
  Result := Default(TCaptureFrame);
  Result.Width := 320; Result.Height := 240; Result.Stride := 320*4;
  Result.PixelFormat := cpfBgra32;
  Result.TimestampMilliseconds := GetTickCount64;
  SetLength(Result.Pixels, Result.Stride*Result.Height);
  FillChar(Result.Pixels[0], Length(Result.Pixels), 96);
end;

procedure RunDelayedAndFallback(AFail: Boolean);
var
  Primary, Secondary: TDelayedOutput;
  PrimaryRef, SecondaryRef, Chain: IVideoEncoder;
  Worker: TLatestFrameVideoEncoder;
  WorkerRef: IVideoEncoder;
  Packets: TPackets;
  Sink: IEncodedVideoPacketSink;
  Frame: TCaptureFrame;
  Stats: TLatestFrameVideoEncoderStatistics;
  Deadline: QWord;
begin
  Primary := TDelayedOutput.Create; Primary.FailPump := AFail; PrimaryRef := Primary;
  Secondary := TDelayedOutput.Create; SecondaryRef := Secondary;
  Chain := TFallbackVideoEncoder.Create(PrimaryRef, SecondaryRef, 0);
  Worker := TLatestFrameVideoEncoder.Create(Chain); WorkerRef := Worker;
  Packets := TPackets.Create; Sink := Packets;
  Frame := MakeFrame;
  try
    Worker.Configure(DefaultH264EncoderConfiguration(320,240,24,2000000));
    Worker.EncodeFrame(Frame, Sink);
    if AFail then
    begin
      Deadline := GetTickCount64 + 1000;
      repeat
        Stats := Worker.Statistics;
        if Stats.OutputPumpCalls > 0 then Break;
        Sleep(1);
      until GetTickCount64 >= Deadline;
      Check(Stats.OutputPumpCalls > 0, 'Failure path was never serviced');
      Check(not Packets.WaitForPacket(Frame.TimestampMilliseconds, 60), 'Failed encoder emitted output');
      Inc(Frame.TimestampMilliseconds);
      Worker.EncodeFrame(Frame, Sink);
    end;
    Check(Packets.WaitForPacket(Frame.TimestampMilliseconds, 1000),
      'Delayed final output requires another input or Drain');
    Stats := Worker.Statistics;
    Check((Stats.LastError = '') and (Stats.OutputPumpCalls > 0), 'Worker output pump failed');
    Worker.Reset;
    Check((Primary.Drains = 0) and (Secondary.Drains = 0), 'Test used terminal drain');
    if AFail then Check((Primary.Encodes = 1) and (Secondary.Encodes = 1), 'Fallback lost the refresh')
    else Check(Primary.Encodes = 1, 'Output service submitted duplicate images');
    WriteLn('Delayed single input / fallback=', AFail, ': output without next frame or drain: OK');
  finally
    Worker.Reset; WorkerRef := nil; Chain := nil; Sink := nil;
    PrimaryRef := nil; SecondaryRef := nil; ClearCaptureFrame(Frame);
  end;
end;

procedure CheckPressure;
var S: TLatestFrameVideoEncoderStatistics; I: Integer;
begin
  S := Default(TLatestFrameVideoEncoderStatistics);
  S.CumulativeFramesEncoded := 1; S.LastEncoderCompletionTick := 1000;
  S.LastEncoderCallMilliseconds := 235;
  Check(LocalSenderCongestionLevel(S,0,1100,0,10)=vclElevated,'Fresh slow call ignored');
  for I := 1 to 12 do
    Check(LocalSenderCongestionLevel(S,1,1100+I*5000,0,10)=vclClear,'Idle reused old call');
  Check(LocalSenderCongestionLevel(S,0,7000,0,10)=vclClear,'Expired unseen sample charged');
  Check(LocalSenderCongestionLevel(S,0,900,0,10)=vclClear,'Future sample charged');
  Check(LocalSenderCongestionLevel(S,1,7000,10,10)=vclSevere,'New replacements ignored');
  Check(LocalSenderCongestionLevel(S,1,7000,0,960)=vclSevere,'CPU pressure ignored');
  S.EncoderCallInProgress := True; S.EncoderCallStartedTick := 7100;
  Check(LocalSenderCongestionLevel(S,1,7400,0,10)=vclElevated,'Running slow call ignored');
  Check(LocalSenderCongestionLevel(S,1,7700,0,10)=vclSevere,'Stuck call hidden by no completions');
  S.EncoderCallInProgress := False;
  for I := 2 to 5 do
  begin
    S.CumulativeFramesEncoded := I; S.LastEncoderCompletionTick := I*5000;
    Check(LocalSenderCongestionLevel(S,I-1,I*5000,0,10)=vclElevated,'Sustained new pressure ignored');
  end;
  S.LastEncoderCallMilliseconds := 15;
  S.LastQueueAgeMilliseconds := 500;
  Check(LocalSenderCongestionLevel(S,4,25000,0,10)=vclSevere,'Fresh queue pressure ignored');
  WriteLn('Sender pressure freshness, idle, resume, queue, CPU and running stalls: OK');
end;

procedure RunHardware(AGpu: Boolean);
var
  Encoder, Chain, WorkerRef: IVideoEncoder;
  Worker: TLatestFrameVideoEncoder;
  Packets: TPackets;
  Sink: IEncodedVideoPacketSink;
  Frame: TCaptureFrame;
  Capture: IScreenCapture;
  Config: TVideoEncoderConfiguration;
  Packet: TEncodedVideoPacket;
  Decoder: IVideoDecoder;
  Decoded: TDecoded;
  DecodedSink: IDecodedVideoFrameSink;
  Deadline, Started, FirstGeneration: QWord;
  CaptureStats: TCaptureWorkerStatistics;
  ChangeStats: TVideoChangeStatistics;
  EncodingStats: TVideoEncodingStatistics;
  Activity: TVideoSenderActivity;
  Recovery: TVideoRecoveryController;
  I: Integer;
begin
  Frame := Default(TCaptureFrame);
  if AGpu then
  begin
    Capture := CreateWindowsScreenCapture;
    Capture.Start;
    Deadline := GetTickCount64 + 2000;
    while not Capture.CaptureFrame(Frame) do
      Check(GetTickCount64 < Deadline, 'No frame for hardware surface test');
    Check(Assigned(Frame.Surface), 'GPU hardware test requires a real DXGI surface');
  end
  else Frame := MakeFrame;
  Config := DefaultH264EncoderConfiguration(Frame.Width,Frame.Height,24,4000000);
  Encoder := TWindowsMediaFoundationHardwareH264Encoder.Create;
  { Exercise the production wrapper chain; fallback is checked explicitly below. }
  Chain := TFallbackVideoEncoder.Create(Encoder,TWindowsMediaFoundationH264Encoder.Create,0);
  Worker := TLatestFrameVideoEncoder.Create(Chain); WorkerRef := Worker;
  Packets := TPackets.Create; Sink := Packets;
  try
    Worker.Configure(Config);
    FirstGeneration := Worker.Statistics.Generation;
    Check(FirstGeneration > 0, 'Initial encoder generation missing');
    Frame.TimestampMilliseconds := GetTickCount64;
    Started := GetTickCount64;
    Worker.EncodeFrame(Frame,Sink);
    Check(Packets.WaitForPacket(Frame.TimestampMilliseconds,3000),
      'Real hardware single input did not emit output before next input/Drain: '+Worker.Statistics.LastError);
    Check(Pos('automatic fallback:',Worker.EncoderName)=0,'Real hardware test silently used software');
    Packet := Packets.Snapshot;
    Check(vpfKeyFrame in Packet.Flags,'First hardware output is not a keyframe');
    Decoder := TWindowsMediaFoundationH264Decoder.Create(True);
    Decoded := TDecoded.Create; DecodedSink := Decoded;
    Decoder.Configure(Config);
    Decoder.DecodePacket(Packet,DecodedSink);
    Check(Decoded.Timestamp=Frame.TimestampMilliseconds,'Single hardware frame did not decode with its timestamp');
    WriteLn('Hardware single input GPU=',AGpu,': delivered and decoded in ',
      GetTickCount64-Started,' ms without next input or drain: OK');
    { Feed the actual decoded watermark into the real idle watchdog for60s. }
    CaptureStats := Default(TCaptureWorkerStatistics); CaptureStats.State := cwsRunning;
    ChangeStats := Default(TVideoChangeStatistics); ChangeStats.FramesForwarded := 1;
    ChangeStats.LastChangedTick := 1000;
    EncodingStats := Default(TVideoEncodingStatistics);
    EncodingStats.LastFrameTimestampMilliseconds := Frame.TimestampMilliseconds;
    EncodingStats.LastPacketTimestampMilliseconds := Packet.TimestampMilliseconds;
    Recovery := TVideoRecoveryController.Create(6000,10000,3);
    try
      Recovery.Observe(2000,1,Decoded.Timestamp);
      for I := 3 to 62 do
      begin
        CaptureStats.LastCompletedIterationTick := I*1000;
        Activity := BuildVideoSenderActivity(I*1000,CaptureStats,ChangeStats,EncodingStats,0);
        Check(Activity.Idle,'Delivered final hardware frame did not qualify for idle');
        Recovery.NoteSenderActivity(Activity,I*1000);
        Check(not Recovery.Observe(I*1000,1,Decoded.Timestamp),'Healthy idle requested recovery');
      end;
    finally Recovery.Free; end;
    Check(Worker.RequestKeyFrame,'Hardware refresh keyframe control unavailable');
    Frame.TimestampMilliseconds := GetTickCount64;
    Worker.EncodeFrame(Frame,Sink);
    Check(Packets.WaitForPacket(Frame.TimestampMilliseconds,3000),'Static keyframe output still needs another input');
    Packet := Packets.Snapshot;
    Check(vpfKeyFrame in Packet.Flags,'Requested static refresh is not a keyframe');
    Decoder.DecodePacket(Packet,DecodedSink);
    Check(Decoded.Timestamp=Frame.TimestampMilliseconds,'Static refresh timestamp lost');
    Check(Worker.Statistics.FramesQueued=2,'Idle service submitted extra frames');
    Worker.Drain(Sink);
    Worker.Reset;
    Worker.Configure(Config);
    Check(Worker.Statistics.Generation = FirstGeneration + 1,
      'Encoder rebuild did not advance pressure generation');
    Inc(Frame.TimestampMilliseconds);
    Worker.EncodeFrame(Frame,Sink);
    Check(Packets.WaitForPacket(Frame.TimestampMilliseconds,3000),'Output pump did not survive reconfigure');
    WriteLn('Hardware GPU=',AGpu,': verified 60s simulated idle, static keyframe and reconfigure: OK');
  finally
    Worker.Reset; WorkerRef := nil; Chain := nil; Encoder := nil;
    if Assigned(Decoder) then Decoder.Reset;
    Decoder := nil; DecodedSink := nil; Sink := nil;
    ClearCaptureFrame(Frame);
    if Assigned(Capture) then Capture.Stop;
  end;
end;

begin
  try
    CheckPressure;
    RunDelayedAndFallback(False);
    RunDelayedAndFallback(True);
    RunHardware(False);
    RunHardware(True);
    WriteLn('LetsAssist asynchronous encoder output tests: OK');
  except on E: Exception do begin WriteLn(E.ClassName,': ',E.Message); Halt(1); end; end;
end.
