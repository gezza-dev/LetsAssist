program VideoEncoderOutputNotificationTests;
{$mode objfpc}{$H+}{$interfaces com}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes, SysUtils, LetsAssistCaptureIntf,
 LetsAssistVideoEncoderIntf, LetsAssistLatestFrameVideoEncoder;
type
 TProbe = class(TInterfacedObject, IVideoEncoder, IVideoEncoderOutputPump,
   IVideoEncoderOutputNotification)
 private
  FLock: TRTLCriticalSection;
  FOwner: TThreadID;
  FCallback: TVideoOutputReady;
  FContext: Pointer;
  FReady, FConfigured: Boolean;
 public
  constructor Create;
  destructor Destroy; override;
  function EncoderName: string;
  procedure Configure(const Config: TVideoEncoderConfiguration);
  procedure EncodeFrame(const Frame: TCaptureFrame; const Sink: IEncodedVideoPacketSink);
  procedure Drain(const Sink: IEncodedVideoPacketSink);
  procedure Reset;
  function IsConfigured: Boolean;
  function PumpOutput(const Sink: IEncodedVideoPacketSink): Boolean;
  procedure PumpReadyOutput(const Sink: IEncodedVideoPacketSink);
  function SetOutputNotification(Callback: TVideoOutputReady; Context: Pointer): Boolean;
  procedure Publish;
  function NotificationRemoved: Boolean;
 end;
 TSink = class(TInterfacedObject, IEncodedVideoPacketSink)
  Event: PRTLEvent;
  Count: Integer;
  constructor Create;
  destructor Destroy; override;
  procedure ConsumePacket(const Packet: TEncodedVideoPacket);
 end;
procedure Check(Value: Boolean; const Text: string);
begin if not Value then raise Exception.Create(Text);end;
constructor TProbe.Create; begin inherited Create;InitCriticalSection(FLock);end;
destructor TProbe.Destroy;begin DoneCriticalSection(FLock);inherited Destroy;end;
function TProbe.EncoderName: string;begin Result:='Asynchronous output probe';end;
procedure TProbe.Configure(const Config: TVideoEncoderConfiguration);
begin FOwner:=TThread.CurrentThread.ThreadID;FConfigured:=True;FReady:=False;end;
procedure TProbe.EncodeFrame(const Frame: TCaptureFrame; const Sink: IEncodedVideoPacketSink);
begin Check(FOwner=TThread.CurrentThread.ThreadID,'Encode off owner');end;
procedure TProbe.Drain(const Sink: IEncodedVideoPacketSink);begin PumpReadyOutput(Sink);end;
procedure TProbe.Reset;
begin Check(NotificationRemoved,'Reset before notification removal');FConfigured:=False;end;
function TProbe.IsConfigured: Boolean;begin Result:=FConfigured;end;
function TProbe.SetOutputNotification(Callback: TVideoOutputReady; Context: Pointer): Boolean;
begin
 Check(FOwner=TThread.CurrentThread.ThreadID,'Notification registration off owner');
 EnterCriticalSection(FLock);
 try FCallback:=Callback;FContext:=Context;Result:=True;
 finally LeaveCriticalSection(FLock);end;
end;
function TProbe.NotificationRemoved: Boolean;
begin EnterCriticalSection(FLock);try Result:=not Assigned(FCallback);finally LeaveCriticalSection(FLock);end;end;
procedure TProbe.Publish;
begin EnterCriticalSection(FLock);try FReady:=True;if Assigned(FCallback) then FCallback(FContext);finally LeaveCriticalSection(FLock);end;end;
procedure TProbe.PumpReadyOutput(const Sink: IEncodedVideoPacketSink);
var Ready: Boolean;Packet: TEncodedVideoPacket;
begin
 Check(FOwner=TThread.CurrentThread.ThreadID,'Output off owner');
 EnterCriticalSection(FLock);try Ready:=FReady;FReady:=False;finally LeaveCriticalSection(FLock);end;
 if Ready then begin Packet:=Default(TEncodedVideoPacket);Packet.Data:=TBytes.Create(7);Sink.ConsumePacket(Packet);end;
end;
function TProbe.PumpOutput(const Sink: IEncodedVideoPacketSink): Boolean;
begin PumpReadyOutput(Sink);Result:=False;end;
constructor TSink.Create;begin inherited Create;Event:=RTLEventCreate;end;
destructor TSink.Destroy;begin RTLEventDestroy(Event);inherited Destroy;end;
procedure TSink.ConsumePacket(const Packet: TEncodedVideoPacket);
begin Inc(Count);RTLEventSetEvent(Event);end;
var Probe: TProbe;Encoder,WorkerRef: IVideoEncoder;Worker: TLatestFrameVideoEncoder;
 Sink: TSink;SinkRef: IEncodedVideoPacketSink;Frame: TCaptureFrame;Cycle: Integer;Deadline,Start: QWord;
begin
 try
  Probe:=TProbe.Create;Encoder:=Probe;Worker:=TLatestFrameVideoEncoder.Create(Encoder);WorkerRef:=Worker;
  Sink:=TSink.Create;SinkRef:=Sink;
  Frame:=Default(TCaptureFrame);Frame.Width:=16;Frame.Height:=16;Frame.Stride:=64;
  Frame.PixelFormat:=cpfBgra32;SetLength(Frame.Pixels,1024);
  try
   for Cycle:=1 to 5 do begin
    Worker.Configure(DefaultH264EncoderConfiguration(16,16,30,6000000));
    Worker.EncodeFrame(Frame,SinkRef);Deadline:=GetTickCount64+1000;
    while (Worker.Statistics.FramesEncoded<1) and (GetTickCount64<Deadline) do Sleep(1);
    Check(Worker.Statistics.FramesEncoded=1,'Input was not accepted');
    RTLEventResetEvent(Sink.Event);Start:=GetTickCount64;Probe.Publish;
    RTLEventWaitFor(Sink.Event,1000);
    Check(Sink.Count=Cycle,'Ready packet required another captured image');
    Check(Worker.Statistics.FramesEncoded=1,'Output notification fed another image');
    WriteLn('PASS cycle=',Cycle,' no-input output wake_ms=',GetTickCount64-Start);
    Worker.Reset;Check(Probe.NotificationRemoved,'Callback survived owner shutdown');
    Probe.Publish; { Removed callback must never touch the old worker event. }
   end;
  finally Worker.Reset;WorkerRef:=nil;Encoder:=nil;SinkRef:=nil;ClearCaptureFrame(Frame);end;
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
