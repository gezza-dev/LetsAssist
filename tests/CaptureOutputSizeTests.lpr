program CaptureOutputSizeTests;
{$mode objfpc}{$H+}{$interfaces com}
uses SysUtils,LetsAssistCaptureWorker,LetsAssistCaptureIntf,LetsAssistVideoEncoderIntf,LetsAssistVideoEncodingPipeline;
type
  TSizedCapture=class(TInterfacedObject,IScreenCapture,ICaptureOutputSizeControl)
    Width,Height,Requests:Cardinal;
    function SetMaximumDimensions(W,H:Cardinal):Boolean;
    function BackendName:string;
    procedure Start;
    procedure Stop;
    function IsActive:Boolean;
    function CaptureFrame(out F:TCaptureFrame):Boolean;
  end;
  TSurface=class(TInterfacedObject,ICaptureFrameSurface)
    function BackendName:string;
    procedure Materialize(out Pixels:TBytes;out Stride:Cardinal);
  end;
  TNativeEncoder=class(TInterfacedObject,IVideoEncoder)
    Config:TVideoEncoderConfiguration;Configurations,Frames:Cardinal;
    function EncoderName:string;
    procedure Configure(const C:TVideoEncoderConfiguration);
    procedure EncodeFrame(const F:TCaptureFrame;const Sink:IEncodedVideoPacketSink);
    procedure Drain(const Sink:IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured:Boolean;
  end;
  TOutput=class(TInterfacedObject,IEncodedVideoPacketSink,IVideoEncoderConfigurationSink)
    procedure ConsumePacket(const P:TEncodedVideoPacket);
    procedure SendConfiguration(const C:TVideoEncoderConfiguration);
  end;
function TSizedCapture.SetMaximumDimensions(W,H:Cardinal):Boolean;
begin Width:=W;Height:=H;Inc(Requests);Result:=True;end;
function TSizedCapture.BackendName:string;begin Result:='native size fixture';end;
procedure TSizedCapture.Start;begin end;
procedure TSizedCapture.Stop;begin end;
function TSizedCapture.IsActive:Boolean;begin Result:=True;end;
function TSizedCapture.CaptureFrame(out F:TCaptureFrame):Boolean;begin F:=Default(TCaptureFrame);Result:=False;end;
function TSurface.BackendName:string;begin Result:='opaque fixture';end;
procedure TSurface.Materialize(out Pixels:TBytes;out Stride:Cardinal);
begin raise Exception.Create('Unexpected CPU materialization');end;
function TNativeEncoder.EncoderName:string;begin Result:='native fixture';end;
procedure TNativeEncoder.Configure(const C:TVideoEncoderConfiguration);begin Config:=C;Inc(Configurations);end;
procedure TNativeEncoder.EncodeFrame(const F:TCaptureFrame;const Sink:IEncodedVideoPacketSink);
begin
  if not Assigned(F.Surface) or (Length(F.Pixels)<>0) or
    (Config.Width<>F.Width) or (Config.Height<>F.Height) then
    raise Exception.Create('Incorrect native surface routing or dimensions');
  Inc(Frames);
end;
procedure TNativeEncoder.Drain(const Sink:IEncodedVideoPacketSink);begin end;
procedure TNativeEncoder.Reset;begin end;
function TNativeEncoder.IsConfigured:Boolean;begin Result:=True;end;
procedure TOutput.ConsumePacket(const P:TEncodedVideoPacket);begin end;
procedure TOutput.SendConfiguration(const C:TVideoEncoderConfiguration);begin end;
var Capture:TSizedCapture;Backend:IScreenCapture;Encoder:TNativeEncoder;Ref:IVideoEncoder;
  Output:TOutput;Packets:IEncodedVideoPacketSink;ConfigSink:IVideoEncoderConfigurationSink;
  Pipeline:TAdaptiveVideoEncodingPipeline;Sink:ICaptureFrameSink;Frame:TCaptureFrame;
  Profile:TVideoProfileConfiguration;
procedure Submit(W,H:Cardinal);
begin Frame.Width:=W;Frame.Height:=H;Frame.Stride:=W*4;Frame.TimestampMilliseconds:=GetTickCount64;Sink.ConsumeFrame(Frame);end;
begin
  Capture:=TSizedCapture.Create;Backend:=Capture;Encoder:=TNativeEncoder.Create;Ref:=Encoder;
  Output:=TOutput.Create;Packets:=Output;ConfigSink:=Output;
  Pipeline:=TAdaptiveVideoEncodingPipeline.Create(Ref,ConfigSink,Packets,30,6000000,1280,720);Sink:=Pipeline;
  Pipeline.AttachCaptureSizeControl(Backend);
  if (Capture.Width<>1280) or (Capture.Height<>720) then raise Exception.Create('Initial sizing not requested');
  Frame:=Default(TCaptureFrame);Frame.Surface:=TSurface.Create;Submit(640,480);
  Pipeline.RequestMaximumDimensions(320,240);
  if (Capture.Width<>320) or (Capture.Height<>240) then raise Exception.Create('New size not requested');
  Submit(640,480);if Encoder.Frames<>1 then raise Exception.Create('Old oversized retained refresh admitted');
  Submit(320,240);
  if (Encoder.Frames<>2) or (Encoder.Configurations<>2) then raise Exception.Create('Native resize not configured');
  Profile:=VideoQualityProfileConfiguration(vqpQuality);Profile.MaxWidth:=1280;Profile.MaxHeight:=720;
  Pipeline.RequestProfile(Profile,6000000);Submit(640,480);
  if (Capture.Width<>1280) or (Encoder.Frames<>3) then raise Exception.Create('Profile sizing not restored');
  Submit(1280,720);if Encoder.Configurations<>4 then raise Exception.Create('Source size change was not reconfigured');
  Pipeline.RequestProfile(Profile,6000000);Submit(1280,720);
  if (Encoder.Config.FramesPerSecondNumerator<>60) or (Encoder.Config.TargetBitrateBitsPerSecond<>6000000) then
    raise Exception.Create('60 FPS profile not delivered to encoder');
  Profile:=VideoQualityProfileConfiguration(vqpBalanced);
  Pipeline.RequestProfile(Profile,6000000);Submit(1280,720);
  if Encoder.Config.FramesPerSecondNumerator<>30 then raise Exception.Create('30 FPS profile not restored');
  if Pipeline.Statistics.Preparation.CpuResizeFrames<>0 then raise Exception.Create('Native frames resized on CPU');
  Pipeline.Finish;ClearCaptureFrame(Frame);Sink:=nil;Backend:=nil;Ref:=nil;Packets:=nil;ConfigSink:=nil;
  WriteLn('PASS optional capture sizing: initial/profile/native-size changes, old retained refresh gate, surface passthrough without materialization');
end.
