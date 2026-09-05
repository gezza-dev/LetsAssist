unit LetsAssistLatestVideoFrame;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistVideoDecoderIntf,
  SysUtils;

type
  TLatestVideoFrameStatistics = record
    FramesReceived: QWord;
    LastFrameTimestampMilliseconds: QWord;
    FramesReplaced: QWord;
    FramesDisplayed: QWord;
    Generation: QWord;
    HasFrame: Boolean;
    LastDisplayQueueLatencyMilliseconds: QWord;
    MaximumDisplayQueueLatencyMilliseconds: QWord;
  end;

  TLatestDecodedVideoFrame = class(TInterfacedObject,
    IDecodedVideoFrameSink)
  private
    FFrame: TDecodedVideoFrame;
    FFramesReceived: QWord;
    FLastFrameTimestampMilliseconds: QWord;
    FFramesReplaced: QWord;
    FFramesDisplayed: QWord;
    FGeneration: QWord;
    FLastDisplayQueueLatencyMilliseconds: QWord;
    FLock: TRTLCriticalSection;
    FMaximumDisplayQueueLatencyMilliseconds: QWord;
    FStoredAtMilliseconds: QWord;
  public
    constructor Create;
    destructor Destroy; override;
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
    procedure Clear;
    function Statistics: TLatestVideoFrameStatistics;
    function TryTakeLatest(out AFrame: TDecodedVideoFrame;
      out AGeneration: QWord): Boolean;
  end;

implementation

constructor TLatestDecodedVideoFrame.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TLatestDecodedVideoFrame.Destroy;
begin
  Clear;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TLatestDecodedVideoFrame.ConsumeDecodedFrame(
  const AFrame: TDecodedVideoFrame);
begin
  ValidateDecodedVideoFrame(AFrame);
  EnterCriticalSection(FLock);
  try
    if (Length(FFrame.Pixels) > 0) or Assigned(FFrame.Surface) then
    begin
      Inc(FFramesReplaced);
      ClearDecodedVideoFrame(FFrame);
    end;
    FFrame := AFrame;
    if Length(AFrame.Pixels) > 0 then
      FFrame.Pixels := Copy(AFrame.Pixels);
    FStoredAtMilliseconds := GetTickCount64;
    Inc(FFramesReceived);
    FLastFrameTimestampMilliseconds := AFrame.TimestampMilliseconds;
    Inc(FGeneration);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLatestDecodedVideoFrame.Clear;
begin
  EnterCriticalSection(FLock);
  try
    ClearDecodedVideoFrame(FFrame);
    FFramesReceived := 0;
    FLastFrameTimestampMilliseconds := 0;
    FFramesReplaced := 0;
    FFramesDisplayed := 0;
    FGeneration := 0;
    FLastDisplayQueueLatencyMilliseconds := 0;
    FMaximumDisplayQueueLatencyMilliseconds := 0;
    FStoredAtMilliseconds := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLatestDecodedVideoFrame.Statistics: TLatestVideoFrameStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result.FramesReceived := FFramesReceived;
    Result.LastFrameTimestampMilliseconds := FLastFrameTimestampMilliseconds;
    Result.FramesReplaced := FFramesReplaced;
    Result.FramesDisplayed := FFramesDisplayed;
    Result.Generation := FGeneration;
    Result.HasFrame := (Length(FFrame.Pixels) > 0) or
      Assigned(FFrame.Surface);
    Result.LastDisplayQueueLatencyMilliseconds :=
      FLastDisplayQueueLatencyMilliseconds;
    Result.MaximumDisplayQueueLatencyMilliseconds :=
      FMaximumDisplayQueueLatencyMilliseconds;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLatestDecodedVideoFrame.TryTakeLatest(
  out AFrame: TDecodedVideoFrame; out AGeneration: QWord): Boolean;
begin
  AFrame := Default(TDecodedVideoFrame);
  AGeneration := 0;
  EnterCriticalSection(FLock);
  try
    Result := (Length(FFrame.Pixels) > 0) or Assigned(FFrame.Surface);
    if Result then
    begin
      AFrame := FFrame;
      FFrame := Default(TDecodedVideoFrame);
      AGeneration := FGeneration;
      Inc(FFramesDisplayed);
      if FStoredAtMilliseconds <= GetTickCount64 then
        FLastDisplayQueueLatencyMilliseconds :=
          GetTickCount64 - FStoredAtMilliseconds
      else
        FLastDisplayQueueLatencyMilliseconds := 0;
      if FLastDisplayQueueLatencyMilliseconds >
        FMaximumDisplayQueueLatencyMilliseconds then
        FMaximumDisplayQueueLatencyMilliseconds :=
          FLastDisplayQueueLatencyMilliseconds;
      FStoredAtMilliseconds := 0;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
