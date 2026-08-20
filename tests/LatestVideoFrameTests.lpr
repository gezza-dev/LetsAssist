program LatestVideoFrameTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistLatestVideoFrame,
  LetsAssistVideoDecoderIntf,
  SysUtils;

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
  Generation: QWord;
  Statistics: TLatestVideoFrameStatistics;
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
    Check(not Statistics.HasFrame and (Statistics.FramesDisplayed = 1) and
      (Statistics.LastDisplayQueueLatencyMilliseconds < 1000),
      'Latest-frame display queue statistics are invalid');
    Buffer.Clear;
    Statistics := Buffer.Statistics;
    Check((Statistics.FramesReceived = 0) and
      (Statistics.FramesDisplayed = 0),
      'Latest-frame statistics were not reset');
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
