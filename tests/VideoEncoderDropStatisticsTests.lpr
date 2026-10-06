program VideoEncoderDropStatisticsTests;
{$mode objfpc}{$H+}{$interfaces com}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes, SysUtils, LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf, LetsAssistLatestFrameVideoEncoder;
type
  TProbeEncoder = class(TInterfacedObject, IVideoEncoder,
    IVideoEncoderDropStatistics, IVideoEncoderRecoveryState, IVideoEncoderInputCompletion)
  private
    FOwner: TThreadID;
    FConfigured: Boolean;
    FDrops, FCompleted: QWord;
  public
    function EncoderName: string;
    procedure Configure(const Config: TVideoEncoderConfiguration);
    procedure EncodeFrame(const Frame: TCaptureFrame; const Sink: IEncodedVideoPacketSink);
    procedure Drain(const Sink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
    function NativeDroppedFrames: QWord;
    function NeedsReconfiguration: Boolean;
    function QueryAppliedBitrate(out Rate: Cardinal): Boolean;
    function QueryCompletedInput(out TimestampMilliseconds:QWord):Boolean;
  end;
  TSink = class(TInterfacedObject, IEncodedVideoPacketSink)
    procedure ConsumePacket(const Packet: TEncodedVideoPacket);
  end;
procedure Check(Value: Boolean; const Text: string);
begin if not Value then raise Exception.Create(Text); end;
procedure TSink.ConsumePacket(const Packet: TEncodedVideoPacket); begin end;
function TProbeEncoder.EncoderName: string; begin Result := 'Owner-thread drop probe'; end;
procedure TProbeEncoder.Configure(const Config: TVideoEncoderConfiguration);
begin FOwner := TThread.CurrentThread.ThreadID; FConfigured := True; FDrops := 0;FCompleted:=0; end;
procedure TProbeEncoder.EncodeFrame(const Frame: TCaptureFrame; const Sink: IEncodedVideoPacketSink);
begin Check(FOwner = TThread.CurrentThread.ThreadID, 'Encoding left its owner thread'); Inc(FDrops, 3);FCompleted:=Frame.TimestampMilliseconds; end;
function TProbeEncoder.QueryCompletedInput(out TimestampMilliseconds:QWord):Boolean;
begin Check(FOwner=TThread.CurrentThread.ThreadID,'Completion queried off native owner');
 Result:=True;TimestampMilliseconds:=FCompleted;end;
procedure TProbeEncoder.Drain(const Sink: IEncodedVideoPacketSink); begin Inc(FDrops, 2); end;
procedure TProbeEncoder.Reset; begin FConfigured := False; FDrops := 0; end;
function TProbeEncoder.IsConfigured: Boolean; begin Result := FConfigured; end;
function TProbeEncoder.NativeDroppedFrames: QWord;
begin Check(FOwner = TThread.CurrentThread.ThreadID, 'Native counters queried off owner thread'); Result := FDrops; end;
function TProbeEncoder.NeedsReconfiguration: Boolean; begin Result := False; end;
function TProbeEncoder.QueryAppliedBitrate(out Rate: Cardinal): Boolean;
begin Rate := 1500000; Result := True; end;
var Encoder: IVideoEncoder; Worker: TLatestFrameVideoEncoder; WorkerRef: IVideoEncoder;
    Sink: IEncodedVideoPacketSink; Frame: TCaptureFrame; Cycle: Integer;
    Deadline: QWord; Rate: Cardinal; Recovery: IVideoEncoderRecoveryState; Completion:IVideoEncoderInputCompletion;Completed:QWord;
begin
 try
  Encoder := TProbeEncoder.Create; Worker := TLatestFrameVideoEncoder.Create(Encoder);
  WorkerRef := Worker; Sink := TSink.Create;
  Frame := Default(TCaptureFrame); Frame.Width := 16; Frame.Height := 16;
  Frame.Stride := 64; Frame.PixelFormat := cpfBgra32; SetLength(Frame.Pixels, 1024);
  try
   Check(Supports(WorkerRef, IVideoEncoderRecoveryState, Recovery), 'Recovery status not forwarded');
   for Cycle := 1 to 5 do begin
    Worker.Configure(DefaultH264EncoderConfiguration(16,16,24,1500000));
    Check(Supports(WorkerRef,IVideoEncoderInputCompletion,Completion),'Completion snapshot missing');
    Completion.QueryCompletedInput(Completed);
    Check(Completed=0,'Previous generation completion leaked');
    Frame.TimestampMilliseconds:=GetTickCount64;
    Worker.EncodeFrame(Frame, Sink);
    Deadline := GetTickCount64 + 1000;
    while (Worker.Statistics.CumulativeNativeDroppedFrames < QWord((Cycle-1)*5+3)) and
      (GetTickCount64 < Deadline) do Sleep(1);
    Check(Worker.Statistics.CumulativeNativeDroppedFrames = QWord((Cycle-1)*5+3), 'Missing or doubled native drop snapshot');
    Deadline:=GetTickCount64+1000;
    repeat Completion.QueryCompletedInput(Completed);if Completed=Frame.TimestampMilliseconds then Break;Sleep(1);
    until GetTickCount64>=Deadline;
    Check(Completed=Frame.TimestampMilliseconds,'Dropped input completion never published');
    Check(Worker.Statistics.CumulativeFramesReplaced = 0, 'Native drops mixed into latest-frame replacement');
    Check(Recovery.QueryAppliedBitrate(Rate) and (Rate = 1500000), 'Applied bitrate status not forwarded');
    Worker.Drain(Sink);
    Check(Worker.Statistics.CumulativeNativeDroppedFrames = QWord(Cycle*5), 'Terminal callback drops lost');
    Worker.Reset;
    Check(Worker.Statistics.CumulativeNativeDroppedFrames = QWord(Cycle*5), 'Native drop totals reset during encoder reconfiguration');
   end;
   WriteLn('PASS native drop owner-thread snapshots, separate counters, drain and five reconfigurations');
  finally
   Worker.Reset;Completion:=nil; Recovery := nil; WorkerRef := nil; Encoder := nil; Sink := nil;
   ClearCaptureFrame(Frame);
  end;
 except on E: Exception do begin WriteLn(StdErr, E.Message); Halt(1); end; end;
end.
