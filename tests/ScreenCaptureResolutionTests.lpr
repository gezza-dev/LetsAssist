program ScreenCaptureResolutionTests;
{$mode objfpc}{$H+}{$interfaces com}
uses {$ifdef UNIX}cthreads,{$endif} SysUtils, LetsAssistDisplayModes, LetsAssistCaptureIntf,
  LetsAssistCaptureWorker, LetsAssistRemoteInputIntf, LetsAssistVideoEncoderIntf,
  LetsAssistVideoEncodingPipeline, LetsAssistScreenSender, LetsAssistVideoSenderAdaptation;
type
  TFixture = class(TInterfacedObject, IDisplayModeControl, IRemoteInputInjector)
    Width, Height: Cardinal;
    FailApply, FailFactory, Enabled: Boolean;
    Permission, RevokeDuringApply:Boolean;
    Restores: Integer;
    function Modes(out Current: Cardinal): TDisplayModes;
    procedure Apply(NativeId: Cardinal);
    procedure Restore;
    function CaptureRegion: TCaptureRegion;
    function Capture: IScreenCapture;
    procedure SetEnabled(Value: Boolean);
    function IsEnabled: Boolean;
    function CanControl:Boolean;
    procedure Inject(const Event: TRemoteInputEvent);
  end;
  TCapture = class(TInterfacedObject, IScreenCapture)
    W, H: Cardinal;
    Active: Boolean;
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out Frame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;
  TEncoder = class(TInterfacedObject, IVideoEncoder, IVideoEncoderKeyFrameControl, IVideoEncoderConfigurationSink, IEncodedVideoPacketSink)
    Configuration: TVideoEncoderConfiguration;
    Configured: Boolean;
    Drains, KeyFrames, Configurations, Resets, Headers: Integer;
    HeaderPending: Boolean;
    function RequestKeyFrame: Boolean;
    function EncoderName: string;
    procedure Configure(const Value: TVideoEncoderConfiguration);
    procedure EncodeFrame(const Frame: TCaptureFrame; const Sink: IEncodedVideoPacketSink);
    procedure Drain(const Sink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
    procedure SendConfiguration(const Value: TVideoEncoderConfiguration);
    procedure ConsumePacket(const Packet: TEncodedVideoPacket);
  end;
procedure Check(Value: Boolean; const Message: string);
begin if not Value then raise Exception.Create(Message); end;
function TFixture.Modes(out Current: Cardinal): TDisplayModes;
begin Current := Width; Result := nil; end;
procedure TFixture.Apply(NativeId: Cardinal);
begin
  if FailApply then raise Exception.Create('Unsupported mode');
  Check(not Enabled, 'Input was not disabled before native geometry change');
  if RevokeDuringApply then Permission:=False;
  Width := NativeId; Height := 32;
end;
procedure TFixture.Restore;
begin Inc(Restores); Width := 64; Height := 32; end;
function TFixture.CaptureRegion: TCaptureRegion;
begin Result := CreateCaptureRegion(0, 0, Width, Height); end;
function TFixture.Capture: IScreenCapture;
var C: TCapture;
begin
  if FailFactory then begin FailFactory := False; raise Exception.Create('Capture recreation failed'); end;
  C := TCapture.Create; C.W := Width; C.H := Height; Result := C;
end;
procedure TFixture.SetEnabled(Value: Boolean); begin Enabled := Value; end;
function TFixture.IsEnabled: Boolean; begin Result := Enabled; end;
function TFixture.CanControl:Boolean;begin Result:=Permission;end;
procedure TFixture.Inject(const Event: TRemoteInputEvent); begin end;
function TCapture.BackendName: string; begin Result := 'synthetic resolution'; end;
procedure TCapture.Start; begin Active := True; end;
procedure TCapture.Stop; begin Active := False; end;
function TCapture.IsActive: Boolean; begin Result := Active; end;
function TCapture.CaptureFrame(out Frame: TCaptureFrame): Boolean;
begin
  Frame := Default(TCaptureFrame); Frame.Width := W; Frame.Height := H;
  Frame.Stride := W * 4; Frame.TimestampMilliseconds := GetTickCount64;
  SetLength(Frame.Pixels, Frame.Stride * H); Result := Active;
end;
function TEncoder.EncoderName: string; begin Result := 'synthetic'; end;
procedure TEncoder.Configure(const Value: TVideoEncoderConfiguration);
begin Configuration := Value; Configured := True; Inc(Configurations); HeaderPending := True; end;
procedure TEncoder.EncodeFrame(const Frame: TCaptureFrame; const Sink: IEncodedVideoPacketSink);
var Packet:TEncodedVideoPacket;
begin
  Check(Configured and not HeaderPending, 'New encoder packet preceded its configuration');
  Packet:=Default(TEncodedVideoPacket);Packet.TimestampMilliseconds:=Frame.TimestampMilliseconds;
  SetLength(Packet.Data,1);Packet.Data[0]:=7;Sink.ConsumePacket(Packet);
end;
function TEncoder.RequestKeyFrame:Boolean;
begin Inc(KeyFrames);Result:=True;end;
procedure TEncoder.Drain(const Sink: IEncodedVideoPacketSink); begin Inc(Drains); end;
procedure TEncoder.Reset; begin Configured := False; Inc(Resets); end;
function TEncoder.IsConfigured: Boolean; begin Result := Configured; end;
procedure TEncoder.SendConfiguration(const Value: TVideoEncoderConfiguration);
begin Check(HeaderPending, 'Configuration did not follow backend recreation'); Inc(Headers); HeaderPending := False; end;
procedure TEncoder.ConsumePacket(const Packet: TEncodedVideoPacket); begin end;
procedure WaitForWidth(Pipeline: TAdaptiveVideoEncodingPipeline; Width: Cardinal);
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 3000;
  while (Pipeline.Statistics.ConfiguredWidth <> Width) and (GetTickCount64 < Deadline) do Sleep(10);
  Check(Pipeline.Statistics.ConfiguredWidth = Width, Format('Video geometry %d instead of %d',[Pipeline.Statistics.ConfiguredWidth,Width]));
end;
var
  Fixture: TFixture;
  Control: IDisplayModeControl;
  Input: IRemoteInputInjector;
  Encoder: TEncoder;
  EncoderRef: IVideoEncoder;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  PacketSink: IEncodedVideoPacketSink;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineRef, Sink: ICaptureFrameSink;
  Changes: TDesktopChangeVideoFrameSink;
  Worker: TCaptureWorker;
  Failed: Boolean;
  PreviousConfigurations, PreviousResets: Integer;
  Parts:TVideoSenderParts;State:TVideoSenderAdaptationState;
begin
  try
    Fixture := TFixture.Create; Control := Fixture; Input := Fixture;
    Fixture.Width := 64; Fixture.Height := 32; Fixture.Enabled := True;
    Fixture.Permission:=True;
    Encoder := TEncoder.Create; EncoderRef := Encoder;
    ConfigurationSink := Encoder; PacketSink := Encoder;
    Pipeline := TAdaptiveVideoEncodingPipeline.Create(EncoderRef, ConfigurationSink,
      PacketSink, 30, 6000000, 1920, 1088);
    PipelineRef := Pipeline;
    Changes := TDesktopChangeVideoFrameSink.Create(PipelineRef, 0, 30, 2);
    Sink := Changes;
    Worker := TCaptureWorker.Create(Fixture.Capture, Sink, 30);
    try
      Worker.StartCapture; WaitForWidth(Pipeline, 64);
      ChangeScreenCaptureDisplayMode(Control, 128, Input, @Fixture.CanControl, @Fixture.Capture,
        Sink, Pipeline, Changes, vqpQuality, Worker);
      WaitForWidth(Pipeline, 128);
      Check(Fixture.Enabled and (Encoder.Drains = 0), 'Resolution change ended input or video stream');
      Check(Encoder.Configuration.TargetBitrateBitsPerSecond = 6000000, 'Resolution change reset bitrate');
      ChangeScreenCaptureDisplayMode(Control,64,Input,@Fixture.CanControl,@Fixture.Capture,
        Sink,Pipeline,Changes,vqpQuality,Worker);
      WaitForWidth(Pipeline,64);
      Check(Fixture.Enabled and (Encoder.Drains=0),'Returning to original resolution stopped input or video');
      ChangeScreenCaptureDisplayMode(Control,128,Input,@Fixture.CanControl,@Fixture.Capture,
        Sink,Pipeline,Changes,vqpQuality,Worker);
      WaitForWidth(Pipeline,128);
      Sleep(100);Worker.StopAndWait(False);
      Parts:=Default(TVideoSenderParts);Parts.Worker:=Worker;Parts.Pipeline:=Pipeline;Parts.Changes:=Changes;
      State:=Default(TVideoSenderAdaptationState);State.RateSnapshot.InputFrames:=100000;
      State.RateSnapshot.OutputFrames:=200000;
      ResetVideoSenderAfterCaptureRestart(State,Parts,GetTickCount64);
      Check((State.RateSnapshot.InputFrames=Worker.Statistics.FramesCaptured) and
        (State.RateSnapshot.OutputFrames=Pipeline.Statistics.PicturesProduced) and
        (State.RateSnapshot.OutputFrames>0),
        'Restart mixed fresh capture counts with old pipeline counters');
      Check(State.FlowRateSnapshot.InputFrames=State.RateSnapshot.InputFrames,
        'Fast observation baseline not rebased');
      Changes.SetExternalCongestionLevel(vclSevere);
      Changes.SetEncoderFrameIntervalMilliseconds(250);
      PreviousConfigurations := Encoder.Configurations;
      PreviousResets := Encoder.Resets;
      ChangeScreenCaptureDisplayMode(Control,128,Input,@Fixture.CanControl,@Fixture.Capture,
        Sink,Pipeline,Changes,vqpQuality,Worker);
      Sleep(100); Worker.StopAndWait(False);
      Check((Encoder.Configurations = PreviousConfigurations + 1) and
        (Encoder.Resets = PreviousResets + 1),
        'Same-size capture restart retained the old encoder');
      Check(Encoder.Headers = Encoder.Configurations,
        'Encoder restart did not send a fresh ordered configuration');
      Check(Encoder.KeyFrames>0,'Same-size capture restart did not request independent key frame');
      Check((Changes.Statistics.EncoderFrameIntervalMilliseconds=0) and
        (Changes.Statistics.ExternalCongestionLevel=vclClear),
        'Old encoder/receiver pressure survived capture restart');
      Fixture.FailApply := True; Failed := False;
      try ChangeScreenCaptureDisplayMode(Control, 192, Input, @Fixture.CanControl, @Fixture.Capture,
        Sink, Pipeline, Changes, vqpQuality, Worker);
      except Failed := True; end;
      Check(Failed and Assigned(Worker) and Fixture.Enabled, 'Rejected mode did not resume capture');
      WaitForWidth(Pipeline, 128); Fixture.FailApply := False; Fixture.FailFactory := True;
      Failed := False;
      try ChangeScreenCaptureDisplayMode(Control, 192, Input, @Fixture.CanControl, @Fixture.Capture,
        Sink, Pipeline, Changes, vqpQuality, Worker);
      except Failed := True; end;
      Check(Failed and (Fixture.Restores = 1) and Fixture.Enabled, 'Failed recreation did not restore display');
      WaitForWidth(Pipeline, 64);
      Fixture.RevokeDuringApply:=True;
      ChangeScreenCaptureDisplayMode(Control,128,Input,@Fixture.CanControl,@Fixture.Capture,
        Sink,Pipeline,Changes,vqpQuality,Worker);
      WaitForWidth(Pipeline,128);
      Check(not Fixture.Enabled,'Resolution restart re-enabled input after permission was withdrawn');
      Check(Encoder.Drains = 0, 'Resolution recovery drained the encoder');
    finally Worker.StopAndWait; Worker.Free; Sink := nil; PipelineRef := nil; end;
    WriteLn('PASS capture resize and same-size encoder recreation, ordered configuration, no EOS/drain, bitrate retained, input geometry gate, native failure and rollback');
  except on E: Exception do begin WriteLn(StdErr, E.Message); DumpExceptionBackTrace(StdErr); Halt(1); end; end;
end.
