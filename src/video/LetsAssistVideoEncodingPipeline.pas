unit LetsAssistVideoEncodingPipeline;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistCaptureWorker,
  LetsAssistVideoEncoderIntf,
  SysUtils;

type
  TVideoEncodingStatistics = record
    FramesSubmitted: QWord;
    PacketsProduced: QWord;
    BytesProduced: QWord;
    LastFrameTimestampMilliseconds: QWord;
    LastPacketTimestampMilliseconds: QWord;
  end;

  TVideoEncodingPipeline = class(TInterfacedObject, ICaptureFrameSink,
    ICaptureFrameSinkLifecycle, IEncodedVideoPacketSink)
  private
    FEncoder: IVideoEncoder;
    FFinished: Boolean;
    FLock: TRTLCriticalSection;
    FOutput: IEncodedVideoPacketSink;
    FStatistics: TVideoEncodingStatistics;
  public
    constructor Create(const AEncoder: IVideoEncoder;
      const AConfiguration: TVideoEncoderConfiguration;
      const AOutput: IEncodedVideoPacketSink);
    destructor Destroy; override;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
    procedure CaptureStarted;
    procedure CaptureStopping;
    procedure Finish;
    function Statistics: TVideoEncodingStatistics;
  end;

implementation

constructor TVideoEncodingPipeline.Create(const AEncoder: IVideoEncoder;
  const AConfiguration: TVideoEncoderConfiguration;
  const AOutput: IEncodedVideoPacketSink);
begin
  inherited Create;
  InitCriticalSection(FLock);
  if not Assigned(AEncoder) then
    raise EArgumentNilException.Create('Video encoder is required');
  if not Assigned(AOutput) then
    raise EArgumentNilException.Create('Encoded video output is required');
  FEncoder := AEncoder;
  FOutput := AOutput;
  FEncoder.Configure(AConfiguration);
end;

destructor TVideoEncodingPipeline.Destroy;
begin
  FOutput := nil;
  if Assigned(FEncoder) then
  begin
    try
      FEncoder.Reset;
    except
      { Destruction must not propagate an encoder reset failure. }
    end;
  end;
  FEncoder := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TVideoEncodingPipeline.ConsumeFrame(const AFrame: TCaptureFrame);
var
  PacketSink: IEncodedVideoPacketSink;
begin
  if FFinished then
    raise EVideoEncoder.Create('Video encoding pipeline is already finished');
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.FramesSubmitted);
    FStatistics.LastFrameTimestampMilliseconds :=
      AFrame.TimestampMilliseconds;
  finally
    LeaveCriticalSection(FLock);
  end;
  PacketSink := Self;
  FEncoder.EncodeFrame(AFrame, PacketSink);
end;

procedure TVideoEncodingPipeline.CaptureStarted;
begin
  if FFinished then
    raise EVideoEncoder.Create('Finished video pipeline cannot be restarted');
end;

procedure TVideoEncodingPipeline.CaptureStopping;
begin
  Finish;
end;

procedure TVideoEncodingPipeline.ConsumePacket(
  const APacket: TEncodedVideoPacket);
begin
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.PacketsProduced);
    Inc(FStatistics.BytesProduced, Length(APacket.Data));
    FStatistics.LastPacketTimestampMilliseconds :=
      APacket.TimestampMilliseconds;
  finally
    LeaveCriticalSection(FLock);
  end;
  FOutput.ConsumePacket(APacket);
end;

procedure TVideoEncodingPipeline.Finish;
var
  PacketSink: IEncodedVideoPacketSink;
begin
  if FFinished then
    Exit;
  PacketSink := Self;
  try
    FEncoder.Drain(PacketSink);
  finally
    try
      FEncoder.Reset;
    finally
      FFinished := True;
    end;
  end;
end;

function TVideoEncodingPipeline.Statistics: TVideoEncodingStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
