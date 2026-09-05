program LatestVideoFrameTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistDecodedVideoFrameFanout,
  LetsAssistLatestVideoFrame,
  LetsAssistVideoDecoderIntf,
  SysUtils;

type
  TCountingFrameSink = class(TInterfacedObject, IDecodedVideoFrameSink)
  public
    Frames: QWord;
    LastTimestamp: QWord;
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
  end;

procedure TCountingFrameSink.ConsumeDecodedFrame(
  const AFrame: TDecodedVideoFrame);
begin
  Inc(Frames);
  LastTimestamp := AFrame.TimestampMilliseconds;
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function MakeFrame(AValue: Byte; ATimestamp: QWord): TDecodedVideoFrame;
begin
  Result := Default(TDecodedVideoFrame);
  Result.PixelFormat := vpfBgra32;
  Result.Width := 4;
  Result.Height := 2;
  Result.Stride := 16;
  Result.TimestampMilliseconds := ATimestamp;
  SetLength(Result.Pixels, 32);
  FillChar(Result.Pixels[0], Length(Result.Pixels), AValue);
end;

procedure Run;
var
  Buffer: TLatestDecodedVideoFrame;
  BufferSink: IDecodedVideoFrameSink;
  Frame: TDecodedVideoFrame;
  Fanout: TDecodedVideoFrameFanout;
  FanoutSink: IDecodedVideoFrameSink;
  Generation: QWord;
  Statistics: TLatestVideoFrameStatistics;
  Secondary: TCountingFrameSink;
  SecondarySink: IDecodedVideoFrameSink;
begin
  Buffer := TLatestDecodedVideoFrame.Create;
  BufferSink := Buffer;
  try
    Frame := MakeFrame(1, 10);
    BufferSink.ConsumeDecodedFrame(Frame);
    ClearDecodedVideoFrame(Frame);
    Frame := MakeFrame(2, 20);
    BufferSink.ConsumeDecodedFrame(Frame);
    ClearDecodedVideoFrame(Frame);
    Frame := MakeFrame(3, 30);
    BufferSink.ConsumeDecodedFrame(Frame);
    ClearDecodedVideoFrame(Frame);

    Statistics := Buffer.Statistics;
    Check((Statistics.FramesReceived = 3) and
      (Statistics.FramesReplaced = 2) and Statistics.HasFrame,
      'Latest-frame replacement statistics are invalid');
    Check(Buffer.TryTakeLatest(Frame, Generation),
      'Latest decoded frame was not available');
    try
      Check((Generation = 3) and (Frame.TimestampMilliseconds = 30) and
        (Frame.Pixels[0] = 3), 'Latest decoded frame was not preserved');
    finally
      ClearDecodedVideoFrame(Frame);
    end;
    Check(not Buffer.TryTakeLatest(Frame, Generation),
      'Latest decoded frame was delivered twice');
    Statistics := Buffer.Statistics;
    Check((Statistics.LastFrameTimestampMilliseconds = 30) and
      not Statistics.HasFrame and (Statistics.FramesDisplayed = 1) and
      (Statistics.LastDisplayQueueLatencyMilliseconds < 1000),
      'Latest-frame display queue statistics are invalid');
    Buffer.Clear;
    Statistics := Buffer.Statistics;
    Check((Statistics.FramesReceived = 0) and
      (Statistics.LastFrameTimestampMilliseconds = 0) and
      (Statistics.FramesDisplayed = 0),
      'Latest-frame statistics were not reset');

    Secondary := TCountingFrameSink.Create;
    SecondarySink := Secondary;
    Fanout := TDecodedVideoFrameFanout.Create(BufferSink);
    FanoutSink := Fanout;
    Fanout.SetSecondary(SecondarySink);
    Frame := MakeFrame(4, 40);
    FanoutSink.ConsumeDecodedFrame(Frame);
    ClearDecodedVideoFrame(Frame);
    Check((Secondary.Frames = 1) and (Secondary.LastTimestamp = 40),
      'Decoded-frame fan-out did not feed the direct presenter sink');
    Check(Buffer.Statistics.FramesReceived = 1,
      'Decoded-frame fan-out did not feed the diagnostic buffer');
    Fanout.SetSecondary(nil);
    Frame := MakeFrame(5, 50);
    FanoutSink.ConsumeDecodedFrame(Frame);
    ClearDecodedVideoFrame(Frame);
    Check(Secondary.Frames = 1,
      'Detached decoded-frame presenter sink still received work');
    FanoutSink := nil;
    SecondarySink := nil;
  finally
    BufferSink := nil;
  end;
end;

begin
  try
    Run;
    WriteLn('LetsAssist latest decoded video frame tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
