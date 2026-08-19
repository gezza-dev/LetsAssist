unit LetsAssistLatestVideoFrame;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistVideoDecoderIntf;

type
  TLatestVideoFrameStatistics = record
    FramesReceived: QWord;
    FramesReplaced: QWord;
    Generation: QWord;
    HasFrame: Boolean;
  end;

  TLatestDecodedVideoFrame = class(TInterfacedObject,
    IDecodedVideoFrameSink)
  private
    FFrame: TDecodedVideoFrame;
    FFramesReceived: QWord;
    FFramesReplaced: QWord;
    FGeneration: QWord;
    FLock: TRTLCriticalSection;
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
    if Length(FFrame.Pixels) > 0 then
    begin
      Inc(FFramesReplaced);
      ClearDecodedVideoFrame(FFrame);
    end;
    FFrame := AFrame;
    FFrame.Pixels := Copy(AFrame.Pixels);
    Inc(FFramesReceived);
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
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLatestDecodedVideoFrame.Statistics: TLatestVideoFrameStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result.FramesReceived := FFramesReceived;
    Result.FramesReplaced := FFramesReplaced;
    Result.Generation := FGeneration;
    Result.HasFrame := Length(FFrame.Pixels) > 0;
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
    Result := Length(FFrame.Pixels) > 0;
    if Result then
    begin
      AFrame := FFrame;
      FFrame := Default(TDecodedVideoFrame);
      AGeneration := FGeneration;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
