program MediaFoundationH264Tests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistCaptureIntf,
  LetsAssistCaptureWorker,
  LetsAssistFallbackVideoEncoder,
  LetsAssistLatestFrameVideoEncoder,
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoEncodingPipeline,
  LetsAssistVideoProtocol,
  LetsAssistVideoSessionPipeline,
  SysUtils,
  Windows,
  WindowsMediaFoundationH264Decoder,
  WindowsMediaFoundationH264Encoder,
  WindowsMediaFoundationEncoderDiscovery,
  WindowsMediaFoundationHardwareH264Encoder,
  WindowsH264Bitstream,
  WindowsScreenCaptureFactory;

type
  TSyntheticVideoCapture = class(TInterfacedObject, IScreenCapture)
  private
    FActive: Boolean;
    FFrameNumber: Cardinal;
  public
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

  THardwareSyntheticVideoCapture = class(TInterfacedObject, IScreenCapture)
  private
    FActive: Boolean;
    FFrameNumber: Cardinal;
  public
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

  TH264PacketCollector = class(TInterfacedObject, IEncodedVideoPacketSink)
  private
    FBytes: QWord;
    FEndPackets: Cardinal;
    FFramePackets: Cardinal;
    FHasPictureParameterSet: Boolean;
    FHasSequenceParameterSet: Boolean;
    FKeyFrames: Cardinal;
  public
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
  end;

  TDecodedFrameCollector = class(TInterfacedObject, IDecodedVideoFrameSink)
  public
    Bytes: QWord;
    Frames: Cardinal;
    LastTimestamp: QWord;
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
  end;

  THardwareDecodedFrameCollector = class(TInterfacedObject,
    IDecodedVideoFrameSink)
  public
    Frames: Cardinal;
    GpuFrames: Cardinal;
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
  end;

  THardwareOutputDecodeSink = class(TInterfacedObject,
    IHardwareH264ProbeOutputSink)
  private
    FOutputs: array[0..31] of array of TBytes;
    FRawInfos: array[0..31] of array of TH264BitstreamInfo;
    FParameterSets: array[0..31] of TBytes;
    function FormatName(AFormat: TH264BitstreamFormat;
      ALengthSize: Byte): string;
  public
    DecodedEncoders: Cardinal;
    CpuDecodedEncoders: Cardinal;
    GpuDecodedEncoders: Cardinal;
    procedure ConsumeHardwareH264Output(AEncoderIndex: DWORD;
      const AData: TBytes);
    procedure VerifyDecodedSequences(AEncoderCount: DWORD);
  end;

  TFailingVideoEncoder = class(TInterfacedObject, IVideoEncoder)
  private
    FConfigured: Boolean;
  public
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

  TNoOutputVideoEncoder = class(TInterfacedObject, IVideoEncoder)
  private
    FConfigured: Boolean;
  public
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

  TDelayedVideoEncoder = class(TInterfacedObject, IVideoEncoder)
  private
    FDelayMilliseconds: Cardinal;
    FEncoder: IVideoEncoder;
  public
    constructor Create(const AEncoder: IVideoEncoder;
      ADelayMilliseconds: Cardinal);
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

  TAlternatingDelayedVideoEncoder = class(TInterfacedObject, IVideoEncoder)
  private
    FCallCount: Cardinal;
    FDelayMilliseconds: Cardinal;
    FEncoder: IVideoEncoder;
  public
    constructor Create(const AEncoder: IVideoEncoder;
      ADelayMilliseconds: Cardinal);
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

  TDecodePacketSink = class(TInterfacedObject, IEncodedVideoPacketSink)
  private
    FDecoder: IVideoDecoder;
    FFrameSink: IDecodedVideoFrameSink;
    FDiagnostic: Boolean;
    FPacketNumber: Cardinal;
  public
    constructor Create(const ADecoder: IVideoDecoder;
      const AFrameSink: IDecodedVideoFrameSink; ADiagnostic: Boolean = False);
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
  end;

  TDirectReceiveWireSink = class(TInterfacedObject, IVideoWireSink)
  private
    FPipeline: TSessionVideoReceivePipeline;
  public
    constructor Create(APipeline: TSessionVideoReceivePipeline);
    procedure ConsumeVideoWireData(const AData: TBytes);
  end;

  TParsingVideoWireSink = class(TInterfacedObject, IVideoWireSink)
  private
    FBytes: QWord;
    FConfigurations: Cardinal;
    FEndMessages: Cardinal;
    FFrames: Cardinal;
    FKeyFrames: Cardinal;
    FParser: TVideoStreamParser;
    FValidator: TVideoStreamStateValidator;
  public
    constructor Create;
    destructor Destroy; override;
    procedure ConsumeVideoWireData(const AData: TBytes);
  end;

function CreateTestFrame(AFrameNumber: Cardinal): TCaptureFrame; forward;
function CreateHardwareTestFrame(AFrameNumber: Cardinal): TCaptureFrame; forward;
procedure Check(ACondition: Boolean; const AMessage: string); forward;

function TSyntheticVideoCapture.BackendName: string;
begin
  Result := 'Synthetic 320x240 BGRA video';
end;

procedure TSyntheticVideoCapture.Start;
begin
  FFrameNumber := 0;
  FActive := True;
end;

procedure TSyntheticVideoCapture.Stop;
begin
  FActive := False;
end;

function TSyntheticVideoCapture.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  if not FActive then
    raise Exception.Create('Synthetic video capture is not active');
  AFrame := CreateTestFrame(FFrameNumber);
  Inc(FFrameNumber);
  Result := True;
end;

function TSyntheticVideoCapture.IsActive: Boolean;
begin
  Result := FActive;
end;

function THardwareSyntheticVideoCapture.BackendName: string;
begin
  Result := 'Synthetic 1280x720 BGRA hardware video';
end;

procedure THardwareSyntheticVideoCapture.Start;
begin
  FFrameNumber := 0;
  FActive := True;
end;

procedure THardwareSyntheticVideoCapture.Stop;
begin
  FActive := False;
end;

function THardwareSyntheticVideoCapture.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  if not FActive then
    raise Exception.Create('Hardware synthetic video capture is not active');
  AFrame := CreateHardwareTestFrame(FFrameNumber);
  Inc(FFrameNumber);
  Result := True;
end;

function THardwareSyntheticVideoCapture.IsActive: Boolean;
begin
  Result := FActive;
end;

procedure TH264PacketCollector.ConsumePacket(
  const APacket: TEncodedVideoPacket);
var
  Index: Integer;
  NalType: Byte;
begin
  if APacket.Codec <> vcH264 then
    raise Exception.Create('Media Foundation returned a non-H.264 packet');
  if vpfEndOfStream in APacket.Flags then
  begin
    Inc(FEndPackets);
    Exit;
  end;
  if Length(APacket.Data) = 0 then
    raise Exception.Create('Media Foundation returned an empty frame packet');
  Inc(FFramePackets);
  Inc(FBytes, Length(APacket.Data));
  for Index := 0 to Length(APacket.Data) - 5 do
  begin
    if (APacket.Data[Index] = 0) and (APacket.Data[Index + 1] = 0) and
      (((APacket.Data[Index + 2] = 1)) or
      ((APacket.Data[Index + 2] = 0) and
      (APacket.Data[Index + 3] = 1))) then
    begin
      if APacket.Data[Index + 2] = 1 then
        NalType := APacket.Data[Index + 3] and $1F
      else
        NalType := APacket.Data[Index + 4] and $1F;
      if NalType = 7 then
        FHasSequenceParameterSet := True
      else if NalType = 8 then
        FHasPictureParameterSet := True;
    end;
  end;
  if vpfKeyFrame in APacket.Flags then
    Inc(FKeyFrames);
end;

procedure TDecodedFrameCollector.ConsumeDecodedFrame(
  const AFrame: TDecodedVideoFrame);
begin
  ValidateDecodedVideoFrame(AFrame);
  if (AFrame.Width <> 320) or (AFrame.Height <> 240) or
    (AFrame.Stride <> 1280) then
    raise Exception.Create('Media Foundation decoded frame geometry mismatch');
  if AFrame.Pixels[3] <> $FF then
    raise Exception.Create('Media Foundation decoded BGRA alpha is invalid');
  Inc(Frames);
  Inc(Bytes, Length(AFrame.Pixels));
  LastTimestamp := AFrame.TimestampMilliseconds;
end;

procedure THardwareDecodedFrameCollector.ConsumeDecodedFrame(
  const AFrame: TDecodedVideoFrame);
var
  MaterializedPixels: TBytes;
  MaterializedStride: Cardinal;
begin
  ValidateDecodedVideoFrame(AFrame);
  if (AFrame.Width <> 1280) or (AFrame.Height <> 720) then
    raise Exception.Create('Hardware H.264 decoded frame geometry mismatch');
  if Assigned(AFrame.Surface) then
  begin
    Inc(GpuFrames);
    { Materialize is the GPU-to-CPU readback and NV12-to-BGRA conversion that
      every non-accelerated presentation path depends on, and until now only
      test stubs implemented that method - the real one had no coverage at
      all. It became load-bearing the moment a Remote Desktop session stopped
      building the D3D11 presenter, so it is exercised here on a real decoded
      surface: staging copy, Map on the right array slice, and a full frame of
      conversion. }
    MaterializedPixels := nil;
    MaterializedStride := 0;
    AFrame.Surface.Materialize(MaterializedPixels, MaterializedStride);
    if MaterializedStride <> AFrame.Width * 4 then
      raise Exception.CreateFmt('Materialized stride %d is not %d',
        [MaterializedStride, AFrame.Width * 4]);
    if QWord(Length(MaterializedPixels)) <>
      QWord(MaterializedStride) * AFrame.Height then
      raise Exception.CreateFmt('Materialized buffer is %d bytes, not %d',
        [Length(MaterializedPixels),
        QWord(MaterializedStride) * AFrame.Height]);
    { Opaque alpha on the last pixel proves the conversion reached the end of
      the buffer rather than stopping short or running past it. }
    if MaterializedPixels[Length(MaterializedPixels) - 1] <> $FF then
      raise Exception.Create('Materialized frame did not fill its last pixel');
  end
  else if AFrame.Stride <> 5120 then
    raise Exception.Create('Hardware H.264 decoded BGRA stride mismatch');
  Inc(Frames);
end;

procedure THardwareOutputDecodeSink.ConsumeHardwareH264Output(
  AEncoderIndex: DWORD; const AData: TBytes);
var
  Info: TH264BitstreamInfo;
  OutputIndex: Integer;
begin
  if AEncoderIndex > High(FOutputs) then
    raise Exception.CreateFmt('Hardware H.264 encoder index %d is out of range',
      [AEncoderIndex]);
  if not AnalyzeH264Bitstream(AData, Info) then
    raise Exception.CreateFmt(
      'Hardware H.264 encoder %d output format is unrecognized (%d bytes)',
      [AEncoderIndex, Length(AData)]);
  OutputIndex := Length(FOutputs[AEncoderIndex]);
  SetLength(FOutputs[AEncoderIndex], OutputIndex + 1);
  SetLength(FRawInfos[AEncoderIndex], OutputIndex + 1);
  FOutputs[AEncoderIndex][OutputIndex] := Copy(AData, 0, Length(AData));
  FRawInfos[AEncoderIndex][OutputIndex] := Info;
  WriteLn(Format('Hardware H.264 encoder %d output %d: %s, %d NAL units, '
    + 'SPS=%s PPS=%s IDR=%s (%d bytes)', [AEncoderIndex, OutputIndex + 1,
    FormatName(Info.Format, Info.AvccLengthSize), Info.NalUnits,
    BoolToStr(Info.HasSequenceParameterSet, True),
    BoolToStr(Info.HasPictureParameterSet, True),
    BoolToStr(Info.HasIdr, True), Length(AData)]));
end;

function THardwareOutputDecodeSink.FormatName(AFormat: TH264BitstreamFormat;
  ALengthSize: Byte): string;
begin
  case AFormat of
    hbfAnnexB: Result := 'Annex B';
    hbfAvcc: Result := Format('AVCC/%d-byte lengths', [ALengthSize]);
  else
    Result := 'unknown';
  end;
end;

procedure THardwareOutputDecodeSink.VerifyDecodedSequences(AEncoderCount: DWORD);
var
  Configuration: TVideoEncoderConfiguration;
  CpuDecoder: IVideoDecoder;
  CpuFrames: THardwareDecodedFrameCollector;
  CpuSink: IDecodedVideoFrameSink;
  Decoder: IVideoDecoder;
  FrameCollector: THardwareDecodedFrameCollector;
  FrameSink: IDecodedVideoFrameSink;
  EncoderIndex: DWORD;
  FrameIndex: Integer;
  Extracted: TBytes;
  Info: TH264BitstreamInfo;
  Normalized: TBytes;
  Packet: TEncodedVideoPacket;
  ParameterSets: TBytes;
  HardwareError: string;
begin
  Configuration := DefaultH264EncoderConfiguration(1280, 720, 30, 2000000);
  for EncoderIndex := 0 to AEncoderCount - 1 do
  begin
    SetLength(ParameterSets, 0);
    for FrameIndex := 0 to Length(FOutputs[EncoderIndex]) - 1 do
    begin
      if not NormalizeH264ToAnnexB(FOutputs[EncoderIndex][FrameIndex], nil,
        Normalized, Extracted, Info) then
        Continue;
      if Length(Extracted) > 0 then
        if (Length(ParameterSets) = 0) or
          (Info.HasSequenceParameterSet = True) then
          ParameterSets := Extracted;
    end;
    FParameterSets[EncoderIndex] := Copy(ParameterSets, 0,
      Length(ParameterSets));
    FrameCollector := THardwareDecodedFrameCollector.Create;
    FrameSink := FrameCollector;
    Decoder := TWindowsMediaFoundationH264Decoder.Create(True);
    HardwareError := '';
    try
      try
        Decoder.Configure(Configuration);
        for FrameIndex := 0 to Length(FOutputs[EncoderIndex]) - 1 do
        begin
          if not NormalizeH264ToAnnexB(FOutputs[EncoderIndex][FrameIndex],
            ParameterSets, Normalized, Extracted, Info) then
            Continue;
          Packet := Default(TEncodedVideoPacket);
          try
            Packet.Codec := vcH264;
            if (FrameIndex = 0) or Info.HasIdr then
              Include(Packet.Flags, vpfKeyFrame);
            Packet.TimestampMilliseconds := QWord(FrameIndex) * 33;
            Packet.DurationMilliseconds := 33;
            Packet.Data := Copy(Normalized, 0, Length(Normalized));
            Decoder.DecodePacket(Packet, FrameSink);
          finally
            ClearEncodedVideoPacket(Packet);
          end;
        end;
        Decoder.Drain(FrameSink);
      except
        on E: Exception do
          HardwareError := E.Message;
      end;
      { A decoder that reports DXVA as active and then produces nothing is a
        defect, not a reason to fall back quietly: that is exactly how the
        broken stream-change renegotiation stayed invisible. }
      if (Pos('DXVA', Decoder.DecoderName) > 0) and
        (FrameCollector.Frames = 0) then
        raise Exception.CreateFmt('The H.264 decoder reported DXVA as active '
          + 'but decoded no frames for encoder %d (%s)',
          [EncoderIndex, HardwareError]);
    finally
      FrameSink := nil;
      Decoder := nil;
    end;
    if (HardwareError = '') and (FrameCollector.Frames > 0) then
    begin
      Inc(DecodedEncoders);
      Inc(GpuDecodedEncoders, FrameCollector.GpuFrames);
      WriteLn(Format('Hardware H.264 encoder %d normalized multi-frame decode: '
        + 'OK (%d/%d frames, GPU=%d)', [EncoderIndex, FrameCollector.Frames,
        Length(FOutputs[EncoderIndex]), FrameCollector.GpuFrames]));
      Continue;
    end;

    { Repeat with the CPU decoder to distinguish a DXVA/D3D11 issue from a
      bitstream or encoder-driver issue. }
    CpuFrames := THardwareDecodedFrameCollector.Create;
    CpuSink := CpuFrames;
    CpuDecoder := TWindowsMediaFoundationH264Decoder.Create(False);
    try
      try
        CpuDecoder.Configure(Configuration);
        for FrameIndex := 0 to Length(FOutputs[EncoderIndex]) - 1 do
        begin
          if not NormalizeH264ToAnnexB(FOutputs[EncoderIndex][FrameIndex],
            ParameterSets, Normalized, Extracted, Info) then
            Continue;
          Packet := Default(TEncodedVideoPacket);
          try
            Packet.Codec := vcH264;
            if (FrameIndex = 0) or Info.HasIdr then
              Include(Packet.Flags, vpfKeyFrame);
            Packet.TimestampMilliseconds := QWord(FrameIndex) * 33;
            Packet.DurationMilliseconds := 33;
            Packet.Data := Copy(Normalized, 0, Length(Normalized));
            CpuDecoder.DecodePacket(Packet, CpuSink);
          finally
            ClearEncodedVideoPacket(Packet);
          end;
        end;
        CpuDecoder.Drain(CpuSink);
      except
        on E: Exception do
          HardwareError := HardwareError + '; CPU: ' + E.Message;
      end;
    finally
      CpuSink := nil;
      CpuDecoder := nil;
    end;
    if CpuFrames.Frames > 0 then
    begin
      Inc(DecodedEncoders);
      Inc(CpuDecodedEncoders);
      WriteLn(Format('Hardware H.264 encoder %d normalized multi-frame decode: '
        + 'CPU fallback OK (%d/%d frames)', [EncoderIndex, CpuFrames.Frames,
        Length(FOutputs[EncoderIndex])]));
    end
    else
      raise Exception.CreateFmt(
        'Hardware H.264 encoder %d output was not decodable after Annex B '
        + 'normalization (%d frames; %s)', [EncoderIndex,
        Length(FOutputs[EncoderIndex]), HardwareError]);
  end;
end;

function TFailingVideoEncoder.EncoderName: string;
begin
  Result := 'deterministic failing hardware encoder';
end;

procedure TFailingVideoEncoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  FConfigured := True;
end;

procedure TFailingVideoEncoder.EncodeFrame(const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
begin
  raise EVideoEncoder.Create('deterministic primary encoder failure');
end;

procedure TFailingVideoEncoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
begin
  raise EVideoEncoder.Create('deterministic primary encoder drain failure');
end;

procedure TFailingVideoEncoder.Reset;
begin
  FConfigured := False;
end;

function TFailingVideoEncoder.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

function TNoOutputVideoEncoder.EncoderName: string;
begin
  Result := 'deterministic no-output hardware encoder';
end;

procedure TNoOutputVideoEncoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  FConfigured := True;
end;

procedure TNoOutputVideoEncoder.EncodeFrame(const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
begin
  if not FConfigured then
    raise EVideoEncoder.Create('No-output encoder is not configured');
end;

procedure TNoOutputVideoEncoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
begin
  if not FConfigured then
    raise EVideoEncoder.Create('No-output encoder is not configured');
end;

procedure TNoOutputVideoEncoder.Reset;
begin
  FConfigured := False;
end;

function TNoOutputVideoEncoder.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

constructor TDelayedVideoEncoder.Create(const AEncoder: IVideoEncoder;
  ADelayMilliseconds: Cardinal);
begin
  inherited Create;
  if not Assigned(AEncoder) then
    raise EArgumentNilException.Create('Delayed video encoder is required');
  FEncoder := AEncoder;
  FDelayMilliseconds := ADelayMilliseconds;
end;

function TDelayedVideoEncoder.EncoderName: string;
begin
  Result := 'delayed ' + FEncoder.EncoderName;
end;

procedure TDelayedVideoEncoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  FEncoder.Configure(AConfiguration);
end;

procedure TDelayedVideoEncoder.EncodeFrame(const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
begin
  Sleep(FDelayMilliseconds);
  FEncoder.EncodeFrame(AFrame, APacketSink);
end;

procedure TDelayedVideoEncoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
begin
  FEncoder.Drain(APacketSink);
end;

procedure TDelayedVideoEncoder.Reset;
begin
  FEncoder.Reset;
end;

function TDelayedVideoEncoder.IsConfigured: Boolean;
begin
  Result := FEncoder.IsConfigured;
end;

constructor TAlternatingDelayedVideoEncoder.Create(
  const AEncoder: IVideoEncoder; ADelayMilliseconds: Cardinal);
begin
  inherited Create;
  if not Assigned(AEncoder) then
    raise EArgumentNilException.Create(
      'Alternating delayed video encoder is required');
  FEncoder := AEncoder;
  FDelayMilliseconds := ADelayMilliseconds;
end;

function TAlternatingDelayedVideoEncoder.EncoderName: string;
begin
  Result := 'alternating delayed ' + FEncoder.EncoderName;
end;

procedure TAlternatingDelayedVideoEncoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  FCallCount := 0;
  FEncoder.Configure(AConfiguration);
end;

procedure TAlternatingDelayedVideoEncoder.EncodeFrame(
  const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
begin
  Inc(FCallCount);
  if Odd(FCallCount) then
    Sleep(FDelayMilliseconds);
  FEncoder.EncodeFrame(AFrame, APacketSink);
end;

procedure TAlternatingDelayedVideoEncoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
begin
  FEncoder.Drain(APacketSink);
end;

procedure TAlternatingDelayedVideoEncoder.Reset;
begin
  FCallCount := 0;
  FEncoder.Reset;
end;

function TAlternatingDelayedVideoEncoder.IsConfigured: Boolean;
begin
  Result := FEncoder.IsConfigured;
end;

procedure RunHardwareEncodeDecodeProbe;
var
  Drained: DWORD;
  Encoders: DWORD;
  ErrorText: string;
  Output: DWORD;
  Ready: DWORD;
  Sink: THardwareOutputDecodeSink;
  SinkInterface: IHardwareH264ProbeOutputSink;
begin
  Sink := THardwareOutputDecodeSink.Create;
  SinkInterface := Sink;
  Check(TryProbeHardwareH264EncoderStreaming(Encoders, Ready, Output,
    Drained, SinkInterface, ErrorText), ErrorText);
  Sink.VerifyDecodedSequences(Encoders);
  Check(Sink.DecodedEncoders = Encoders,
    'Not every hardware H.264 synthetic output decoded successfully');
  WriteLn(Format('LetsAssist hardware H.264 encode/decode probe: OK ' +
    '(%d/%d encoders decoded; GPU frames=%d; CPU fallback encoders=%d)',
    [Sink.DecodedEncoders, Encoders, Sink.GpuDecodedEncoders,
    Sink.CpuDecodedEncoders]));
  SinkInterface := nil;
end;

procedure RunH264BitstreamNormalization;
var
  Avcc: TBytes;
  Info: TH264BitstreamInfo;
  Normalized: TBytes;
  Extracted: TBytes;
begin
  { Deterministic AVCC sample: SPS, PPS, and one IDR NAL. }
  SetLength(Avcc, 4 + 3 + 4 + 3 + 4 + 4);
  Avcc[0] := 0; Avcc[1] := 0; Avcc[2] := 0; Avcc[3] := 3;
  Avcc[4] := $67; Avcc[5] := $42; Avcc[6] := $00;
  Avcc[7] := 0; Avcc[8] := 0; Avcc[9] := 0; Avcc[10] := 3;
  Avcc[11] := $68; Avcc[12] := $CE; Avcc[13] := $06;
  Avcc[14] := 0; Avcc[15] := 0; Avcc[16] := 0; Avcc[17] := 4;
  Avcc[18] := $65; Avcc[19] := $88; Avcc[20] := $84; Avcc[21] := $21;
  Check(AnalyzeH264Bitstream(Avcc, Info),
    'H.264 AVCC diagnostic sample was not recognized');
  Check((Info.Format = hbfAvcc) and (Info.AvccLengthSize = 4) and
    Info.HasSequenceParameterSet and Info.HasPictureParameterSet and
    Info.HasIdr, 'H.264 AVCC diagnostic metadata is incorrect');
  Check(NormalizeH264ToAnnexB(Avcc, nil, Normalized, Extracted, Info),
    'H.264 AVCC diagnostic sample was not normalized');
  Check((Length(Normalized) > 4) and (Normalized[0] = 0) and
    (Normalized[1] = 0) and (Normalized[2] = 0) and (Normalized[3] = 1),
    'H.264 AVCC normalization did not produce Annex B start codes');
  Check(Length(Extracted) > 0,
    'H.264 AVCC normalization did not retain SPS/PPS');
  WriteLn('LetsAssist H.264 AVCC-to-Annex-B normalization: OK');
end;

procedure RunHardwareAdapterEncodeDecode;
var
  Configuration: TVideoEncoderConfiguration;
  Decoder: IVideoDecoder;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  FrameCollector: THardwareDecodedFrameCollector;
  FrameNumber: Cardinal;
  FrameSink: IDecodedVideoFrameSink;
  PacketSink: IEncodedVideoPacketSink;
begin
  Configuration := DefaultH264EncoderConfiguration(1280, 720, 30, 2000000);
  Encoder := TWindowsMediaFoundationHardwareH264Encoder.Create;
  { Keep this adapter gate CPU-decoder-only: the probe above separately
    reports whether DXVA can consume the same normalized stream. }
  Decoder := TWindowsMediaFoundationH264Decoder.Create(False);
  FrameCollector := THardwareDecodedFrameCollector.Create;
  FrameSink := FrameCollector;
  PacketSink := TDecodePacketSink.Create(Decoder, FrameSink, True);
  try
    Encoder.Configure(Configuration);
    Decoder.Configure(Configuration);
    for FrameNumber := 0 to 5 do
    begin
      Frame := CreateHardwareTestFrame(FrameNumber);
      try
        Encoder.EncodeFrame(Frame, PacketSink);
      finally
        ClearCaptureFrame(Frame);
      end;
    end;
    Encoder.Drain(PacketSink);
    Check(FrameCollector.Frames = 6, Format(
      'Hardware adapter decoded %d of 6 frames', [FrameCollector.Frames]));
    Encoder.Reset;
    Decoder.Reset;
    WriteLn('LetsAssist hardware H.264 multi-frame adapter: OK (6/6 decoded)');
  finally
    PacketSink := nil;
    FrameSink := nil;
    Decoder := nil;
    Encoder := nil;
  end;
end;

procedure RunAutomaticSoftwareFallback;
var
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  FallbackEncoder: TFallbackVideoEncoder;
  Frame: TCaptureFrame;
  Primary: IVideoEncoder;
  Software: IVideoEncoder;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  Primary := TFailingVideoEncoder.Create;
  Software := TWindowsMediaFoundationH264Encoder.Create;
  FallbackEncoder := TFallbackVideoEncoder.Create(Primary, Software);
  Encoder := FallbackEncoder;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  try
    Encoder.Configure(Configuration);
    Frame := CreateTestFrame(0);
    try
      Encoder.EncodeFrame(Frame, CollectorInterface);
    finally
      ClearCaptureFrame(Frame);
    end;
    Encoder.Drain(CollectorInterface);
    Check(FallbackEncoder.UsingFallback,
      'Automatic video encoder did not select its software fallback');
    Check((Collector.FFramePackets > 0) and (Collector.FEndPackets = 1),
      'Automatic software fallback did not produce a complete H.264 stream');
    WriteLn('LetsAssist H.264 automatic software fallback: OK');
  finally
    CollectorInterface := nil;
    Encoder := nil;
    Software := nil;
    Primary := nil;
  end;
end;

procedure RunRequestedNoOutputSoftwareFallback;
var
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  FallbackEncoder: TFallbackVideoEncoder;
  Frame: TCaptureFrame;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  FallbackEncoder := TFallbackVideoEncoder.Create(
    TNoOutputVideoEncoder.Create, TWindowsMediaFoundationH264Encoder.Create);
  Encoder := FallbackEncoder;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  try
    Encoder.Configure(Configuration);
    Frame := CreateTestFrame(0);
    try
      Encoder.EncodeFrame(Frame, CollectorInterface);
    finally
      ClearCaptureFrame(Frame);
    end;
    Check(Collector.FFramePackets = 0,
      'No-output primary unexpectedly produced an H.264 packet');
    Check(FallbackEncoder.RequestFallback(
      'primary encoder produced no startup packets'),
      'No-output primary did not accept a software fallback request');
    Check(not FallbackEncoder.RequestFallback('duplicate request'),
      'No-output primary accepted duplicate fallback requests');
    Frame := CreateTestFrame(1);
    try
      Encoder.EncodeFrame(Frame, CollectorInterface);
    finally
      ClearCaptureFrame(Frame);
    end;
    Encoder.Drain(CollectorInterface);
    Check(FallbackEncoder.UsingFallback,
      'Requested no-output recovery did not select the software encoder');
    Check((Collector.FFramePackets > 0) and (Collector.FEndPackets = 1),
      'Requested no-output recovery did not produce a complete H.264 stream');
    Check(Pos('primary encoder produced no startup packets',
      Encoder.EncoderName) > 0,
      'Requested no-output recovery did not retain its fallback reason');
    WriteLn('LetsAssist H.264 requested no-output software fallback: OK');
  finally
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure RunLatestFrameNoOutputRecovery;
var
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  FallbackEncoder: TFallbackVideoEncoder;
  Frame: TCaptureFrame;
  StartedAt: QWord;
  Statistics: TLatestFrameVideoEncoderStatistics;
  WorkerEncoder: TLatestFrameVideoEncoder;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  FallbackEncoder := TFallbackVideoEncoder.Create(
    TNoOutputVideoEncoder.Create, TWindowsMediaFoundationH264Encoder.Create);
  WorkerEncoder := TLatestFrameVideoEncoder.Create(FallbackEncoder);
  Encoder := WorkerEncoder;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  try
    Encoder.Configure(Configuration);
    Frame := CreateTestFrame(0);
    try
      Encoder.EncodeFrame(Frame, CollectorInterface);
    finally
      ClearCaptureFrame(Frame);
    end;
    StartedAt := GetTickCount64;
    repeat
      Statistics := WorkerEncoder.Statistics;
      if Statistics.FramesEncoded >= 1 then
        Break;
      Sleep(10);
    until GetTickCount64 >= StartedAt + 2000;
    Check(Statistics.FramesEncoded >= 1,
      'Latest-frame no-output primary did not consume its startup frame');
    Check(Collector.FFramePackets = 0,
      'Latest-frame no-output primary unexpectedly emitted a packet');
    Check(FallbackEncoder.RequestFallback(
      'primary encoder produced no startup packets'),
      'Latest-frame worker did not accept its fallback request');
    Check(WorkerEncoder.RetryRecoveryFrame,
      'Latest-frame worker did not retain its startup recovery frame');
    StartedAt := GetTickCount64;
    repeat
      Statistics := WorkerEncoder.Statistics;
      if Statistics.FramesEncoded >= 2 then
        Break;
      Sleep(10);
    until GetTickCount64 >= StartedAt + 3000;
    Check((Statistics.FramesEncoded >= 2) and
      (Collector.FFramePackets > 0),
      'Latest-frame software recovery did not encode the cached frame');
    Check(Pos('primary encoder produced no startup packets',
      Encoder.EncoderName) > 0,
      'Latest-frame worker did not publish its recovered encoder name');
    Encoder.Drain(CollectorInterface);
    Check(Collector.FEndPackets = 1,
      'Latest-frame software recovery did not finish its H.264 stream');
    WriteLn('LetsAssist latest-frame no-output recovery: OK');
  finally
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure RunSlowPrimarySoftwareFallback;
var
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  FallbackEncoder: TFallbackVideoEncoder;
  Frame: TCaptureFrame;
  FrameNumber: Cardinal;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  FallbackEncoder := TFallbackVideoEncoder.Create(
    TDelayedVideoEncoder.Create(TWindowsMediaFoundationH264Encoder.Create, 30),
    TWindowsMediaFoundationH264Encoder.Create, 5, 2);
  Encoder := FallbackEncoder;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  try
    Encoder.Configure(Configuration);
    for FrameNumber := 0 to 2 do
    begin
      Frame := CreateTestFrame(FrameNumber);
      try
        Encoder.EncodeFrame(Frame, CollectorInterface);
      finally
        ClearCaptureFrame(Frame);
      end;
    end;
    Encoder.Drain(CollectorInterface);
    Check(FallbackEncoder.UsingFallback,
      'Slow primary encoder did not select its software fallback');
    Check((Collector.FFramePackets >= 3) and (Collector.FEndPackets = 1),
      'Latency-triggered fallback did not preserve a complete H.264 stream');
    WriteLn('LetsAssist H.264 slow-primary fallback: OK');
  finally
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure RunLatestFrameEncoderWorker;
var
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  FrameNumber: Cardinal;
  QueuingStarted: QWord;
  Statistics: TLatestFrameVideoEncoderStatistics;
  WorkerEncoder: TLatestFrameVideoEncoder;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  WorkerEncoder := TLatestFrameVideoEncoder.Create(
    TDelayedVideoEncoder.Create(TWindowsMediaFoundationH264Encoder.Create, 200));
  Encoder := WorkerEncoder;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  try
    Encoder.Configure(Configuration);
    Frame := CreateTestFrame(0);
    try
      Encoder.EncodeFrame(Frame, CollectorInterface);
    finally
      ClearCaptureFrame(Frame);
    end;
    Sleep(50);
    QueuingStarted := GetTickCount64;
    for FrameNumber := 1 to 10 do
    begin
      Frame := CreateTestFrame(FrameNumber);
      try
        Encoder.EncodeFrame(Frame, CollectorInterface);
      finally
        ClearCaptureFrame(Frame);
      end;
    end;
    Check(GetTickCount64 - QueuingStarted < 200,
      'Latest-frame worker blocked the capture producer');
    Encoder.Drain(CollectorInterface);
    Statistics := WorkerEncoder.Statistics;
    Check(Statistics.FramesQueued = 11,
      'Latest-frame worker did not account for every submitted frame');
    Check(Statistics.FramesReplaced >= 8,
      'Latest-frame worker retained stale queued frames');
    Check((Statistics.FramesEncoded >= 1) and
      (Statistics.FramesEncoded < Statistics.FramesQueued),
      'Latest-frame worker did not bound encoder work');
    Check(Statistics.MaximumEncoderCallMilliseconds >= 200,
      'Latest-frame worker did not report encoder-call latency');
    Check((Collector.FFramePackets > 0) and (Collector.FEndPackets = 1),
      'Latest-frame worker did not produce a complete H.264 stream');
    WriteLn(Format('LetsAssist latest-frame encoder worker: OK ' +
      '(%d queued, %d replaced, %d encoded)', [Statistics.FramesQueued,
      Statistics.FramesReplaced, Statistics.FramesEncoded]));
  finally
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure RunMovingWindowSoftwareFallback;
var
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  FallbackEncoder: TFallbackVideoEncoder;
  Frame: TCaptureFrame;
  FrameNumber: Cardinal;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  FallbackEncoder := TFallbackVideoEncoder.Create(
    TAlternatingDelayedVideoEncoder.Create(
      TWindowsMediaFoundationH264Encoder.Create, 30),
    TWindowsMediaFoundationH264Encoder.Create, 5, 3, 5);
  Encoder := FallbackEncoder;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  try
    Encoder.Configure(Configuration);
    for FrameNumber := 0 to 5 do
    begin
      Frame := CreateTestFrame(FrameNumber);
      try
        Encoder.EncodeFrame(Frame, CollectorInterface);
      finally
        ClearCaptureFrame(Frame);
      end;
    end;
    Encoder.Drain(CollectorInterface);
    Check(FallbackEncoder.UsingFallback,
      'Moving-window latency detector missed alternating slow calls');
    Check((Collector.FFramePackets >= 6) and (Collector.FEndPackets = 1),
      'Moving-window fallback did not preserve a complete H.264 stream');
    WriteLn('LetsAssist H.264 moving-window fallback: OK');
  finally
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure RunHardwareWorkerPipeline;
var
  Backend: IScreenCapture;
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  Pipeline: TVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  Worker: TCaptureWorker;
begin
  Configuration := DefaultH264EncoderConfiguration(1280, 720, 10, 2000000);
  Backend := THardwareSyntheticVideoCapture.Create;
  Encoder := TWindowsMediaFoundationHardwareH264Encoder.Create;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  Pipeline := TVideoEncodingPipeline.Create(Encoder, Configuration,
    CollectorInterface);
  PipelineInterface := Pipeline;
  Worker := TCaptureWorker.Create(Backend, PipelineInterface, 10, 3);
  try
    Worker.StartCapture;
    Sleep(750);
    Worker.StopAndWait;
    Statistics := Worker.Statistics;
    Check(Statistics.State = cwsStopped,
      'Hardware H.264 worker did not stop cleanly: ' + Statistics.LastError);
    Check(Statistics.FramesCaptured >= 4,
      'Hardware H.264 worker captured too few frames');
    Check((Collector.FFramePackets > 0) and (Collector.FEndPackets = 1),
      'Hardware H.264 worker produced no complete encoded stream');
    WriteLn(Format('LetsAssist hardware H.264 worker: OK ' +
      '(%d captured, %d packets)', [Statistics.FramesCaptured,
      Collector.FFramePackets]));
  finally
    Worker.Free;
    PipelineInterface := nil;
    Pipeline := nil;
    CollectorInterface := nil;
    Encoder := nil;
    Backend := nil;
  end;
end;

constructor TDecodePacketSink.Create(const ADecoder: IVideoDecoder;
  const AFrameSink: IDecodedVideoFrameSink; ADiagnostic: Boolean);
begin
  inherited Create;
  FDecoder := ADecoder;
  FFrameSink := AFrameSink;
  FDiagnostic := ADiagnostic;
  FPacketNumber := 0;
end;

procedure TDecodePacketSink.ConsumePacket(
  const APacket: TEncodedVideoPacket);
var
  Info: TH264BitstreamInfo;
  FormatText: string;
begin
  if vpfEndOfStream in APacket.Flags then
    FDecoder.Drain(FFrameSink)
  else
  begin
    Inc(FPacketNumber);
    if FDiagnostic then
    begin
      if AnalyzeH264Bitstream(APacket.Data, Info) then
      begin
        if Info.Format = hbfAnnexB then
          FormatText := 'Annex B'
        else
          FormatText := 'AVCC';
        WriteLn(Format('Hardware adapter packet %d: %s, %d NAL units, '
          + 'SPS=%s PPS=%s IDR=%s (%d bytes)', [FPacketNumber, FormatText,
          Info.NalUnits,
          BoolToStr(Info.HasSequenceParameterSet, True),
          BoolToStr(Info.HasPictureParameterSet, True),
          BoolToStr(Info.HasIdr, True), Length(APacket.Data)]))
      end
      else
        WriteLn(Format('Hardware adapter packet %d: unrecognized (%d bytes)',
          [FPacketNumber, Length(APacket.Data)]));
    end;
    FDecoder.DecodePacket(APacket, FFrameSink);
  end;
end;

constructor TDirectReceiveWireSink.Create(
  APipeline: TSessionVideoReceivePipeline);
begin
  inherited Create;
  FPipeline := APipeline;
end;

procedure TDirectReceiveWireSink.ConsumeVideoWireData(const AData: TBytes);
begin
  FPipeline.VideoTransportDataReceived(AData);
end;

constructor TParsingVideoWireSink.Create;
begin
  inherited Create;
  FParser := TVideoStreamParser.Create;
  FValidator := TVideoStreamStateValidator.Create;
end;

destructor TParsingVideoWireSink.Destroy;
begin
  FValidator.Free;
  FParser.Free;
  inherited Destroy;
end;

procedure TParsingVideoWireSink.ConsumeVideoWireData(const AData: TBytes);
var
  Message: TVideoWireMessage;
begin
  FParser.Append(AData);
  while FParser.TryRead(Message) do
  begin
    try
      FValidator.Accept(Message);
      case Message.MessageType of
        vwmtConfiguration:
          Inc(FConfigurations);
        vwmtFrame:
          begin
            Inc(FFrames);
            Inc(FBytes, Length(Message.Payload));
            if vwfKeyFrame in Message.Flags then
              Inc(FKeyFrames);
          end;
        vwmtEndOfStream:
          Inc(FEndMessages);
      end;
    finally
      ClearVideoWireMessage(Message);
    end;
  end;
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function CreateTestFrame(AFrameNumber: Cardinal): TCaptureFrame;
const
  WIDTH = 320;
  HEIGHT = 240;
var
  Offset: QWord;
  X: Cardinal;
  Y: Cardinal;
begin
  Result := Default(TCaptureFrame);
  Result.Width := WIDTH;
  Result.Height := HEIGHT;
  Result.Stride := WIDTH * 4;
  Result.PixelFormat := cpfBgra32;
  Result.TimestampMilliseconds := QWord(AFrameNumber) * 33;
  SetLength(Result.Pixels, Result.Stride * Result.Height);
  for Y := 0 to HEIGHT - 1 do
    for X := 0 to WIDTH - 1 do
    begin
      Offset := QWord(Y) * Result.Stride + QWord(X) * 4;
      Result.Pixels[Offset] := Byte((X + AFrameNumber * 3) and $FF);
      Result.Pixels[Offset + 1] := Byte((Y + AFrameNumber * 5) and $FF);
      Result.Pixels[Offset + 2] := Byte((X + Y + AFrameNumber * 7) and $FF);
      Result.Pixels[Offset + 3] := $FF;
    end;
end;

function CreateHardwareTestFrame(AFrameNumber: Cardinal): TCaptureFrame;
const
  WIDTH = 1280;
  HEIGHT = 720;
var
  Offset: QWord;
  X: Cardinal;
  Y: Cardinal;
begin
  Result := Default(TCaptureFrame);
  Result.Width := WIDTH;
  Result.Height := HEIGHT;
  Result.Stride := WIDTH * 4;
  Result.PixelFormat := cpfBgra32;
  Result.TimestampMilliseconds := QWord(AFrameNumber) * 33;
  SetLength(Result.Pixels, Result.Stride * Result.Height);
  for Y := 0 to HEIGHT - 1 do
    for X := 0 to WIDTH - 1 do
    begin
      Offset := QWord(Y) * Result.Stride + QWord(X) * 4;
      Result.Pixels[Offset] := Byte((X div 4 + AFrameNumber * 3) and $FF);
      Result.Pixels[Offset + 1] := Byte((Y div 3 + AFrameNumber * 5) and $FF);
      Result.Pixels[Offset + 2] := Byte((X div 8 + Y div 8 +
        AFrameNumber * 7) and $FF);
      Result.Pixels[Offset + 3] := $FF;
    end;
end;

procedure Run;
var
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  FrameNumber: Cardinal;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  Encoder := TWindowsMediaFoundationH264Encoder.Create;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  try
    Encoder.Configure(Configuration);
    Check(Encoder.IsConfigured, 'Media Foundation encoder did not configure');
    for FrameNumber := 0 to 11 do
    begin
      Frame := CreateTestFrame(FrameNumber);
      try
        Encoder.EncodeFrame(Frame, CollectorInterface);
      finally
        ClearCaptureFrame(Frame);
      end;
    end;
    Encoder.Drain(CollectorInterface);
    Check(Collector.FFramePackets > 0,
      'Media Foundation produced no H.264 frame packets');
    Check(Collector.FBytes > 0,
      'Media Foundation produced no H.264 bytes');
    Check(Collector.FKeyFrames > 0,
      'Media Foundation produced no H.264 key frame');
    Check(Collector.FHasSequenceParameterSet,
      'Media Foundation output contains no Annex B SPS');
    Check(Collector.FHasPictureParameterSet,
      'Media Foundation output contains no Annex B PPS');
    Check(Collector.FEndPackets = 1,
      'Media Foundation drain did not emit one end packet');
    WriteLn(Format('LetsAssist Media Foundation H.264 encode: OK ' +
      '(%d packets, %d bytes, %d key frames)', [Collector.FFramePackets,
      Collector.FBytes, Collector.FKeyFrames]));
    Encoder.Reset;
    Check(not Encoder.IsConfigured,
      'Media Foundation encoder did not reset');
  finally
    Encoder := nil;
    CollectorInterface := nil;
  end;
end;

procedure RunWorkerPipeline;
var
  Backend: IScreenCapture;
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  Pipeline: TVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  Worker: TCaptureWorker;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 10, 500000);
  Backend := TSyntheticVideoCapture.Create;
  Encoder := TWindowsMediaFoundationH264Encoder.Create;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  Pipeline := TVideoEncodingPipeline.Create(Encoder, Configuration,
    CollectorInterface);
  PipelineInterface := Pipeline;
  Worker := TCaptureWorker.Create(Backend, PipelineInterface, 10, 3);
  try
    Worker.StartCapture;
    Sleep(550);
    Worker.StopAndWait;
    Statistics := Worker.Statistics;
    Check(Statistics.State = cwsStopped,
      'H.264 capture worker did not stop cleanly: ' + Statistics.LastError);
    Check(Statistics.FramesCaptured >= 4,
      'H.264 capture worker encoded too few frames');
    Check(Collector.FFramePackets > 0,
      'Worker pipeline produced no H.264 frame packets');
    Check(Collector.FEndPackets = 1,
      'Worker pipeline did not drain on its capture thread');
    Check(not Encoder.IsConfigured,
      'Worker pipeline did not reset Media Foundation on its capture thread');
    WriteLn(Format('LetsAssist capture-to-H.264 worker pipeline: OK ' +
      '(%d captured, %d encoded packets)', [Statistics.FramesCaptured,
      Collector.FFramePackets]));
  finally
    Worker.Free;
    PipelineInterface := nil;
    Pipeline := nil;
    CollectorInterface := nil;
    Encoder := nil;
    Backend := nil;
  end;
end;

procedure RunEncodeDecode;
var
  Configuration: TVideoEncoderConfiguration;
  Decoder: IVideoDecoder;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  FrameCollector: TDecodedFrameCollector;
  FrameNumber: Cardinal;
  FrameSink: IDecodedVideoFrameSink;
  PacketSink: IEncodedVideoPacketSink;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  Encoder := TWindowsMediaFoundationH264Encoder.Create;
  Decoder := TWindowsMediaFoundationH264Decoder.Create(False);
  FrameCollector := TDecodedFrameCollector.Create;
  FrameSink := FrameCollector;
  PacketSink := TDecodePacketSink.Create(Decoder, FrameSink);
  try
    Encoder.Configure(Configuration);
    Decoder.Configure(Configuration);
    for FrameNumber := 0 to 11 do
    begin
      Frame := CreateTestFrame(FrameNumber);
      try
        Encoder.EncodeFrame(Frame, PacketSink);
      finally
        ClearCaptureFrame(Frame);
      end;
    end;
    Encoder.Drain(PacketSink);
    Check(FrameCollector.Frames > 0,
      'Media Foundation decoder produced no BGRA frames');
    Check(FrameCollector.Bytes = QWord(FrameCollector.Frames) * 320 * 240 * 4,
      'Media Foundation decoder produced an invalid byte count');
    WriteLn(Format('LetsAssist Media Foundation H.264 decode: OK ' +
      '(%d BGRA frames, %d bytes)', [FrameCollector.Frames,
      FrameCollector.Bytes]));
    Encoder.Reset;
    Decoder.Reset;
    Check(not Decoder.IsConfigured,
      'Media Foundation decoder did not reset');
  finally
    PacketSink := nil;
    FrameSink := nil;
    Decoder := nil;
    Encoder := nil;
  end;
end;

procedure RunFramedEncodeDecode;
var
  Configuration: TVideoEncoderConfiguration;
  Decoder: IVideoDecoder;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  FrameCollector: TDecodedFrameCollector;
  FrameNumber: Cardinal;
  FrameSink: IDecodedVideoFrameSink;
  Framer: IEncodedVideoPacketSink;
  FramerObject: TVideoPacketFramer;
  Pipeline: TSessionVideoReceivePipeline;
  WireSink: IVideoWireSink;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  Encoder := TWindowsMediaFoundationH264Encoder.Create;
  Decoder := TWindowsMediaFoundationH264Decoder.Create(False);
  FrameCollector := TDecodedFrameCollector.Create;
  FrameSink := FrameCollector;
  Pipeline := TSessionVideoReceivePipeline.Create(Decoder, FrameSink);
  WireSink := TDirectReceiveWireSink.Create(Pipeline);
  FramerObject := TVideoPacketFramer.Create(WireSink);
  Framer := FramerObject;
  try
    FramerObject.SendConfiguration(Configuration);
    Encoder.Configure(Configuration);
    for FrameNumber := 0 to 5 do
    begin
      Frame := CreateTestFrame(FrameNumber);
      try
        Encoder.EncodeFrame(Frame, Framer);
      finally
        ClearCaptureFrame(Frame);
      end;
    end;
    Encoder.Reset;
    Configuration.TargetBitrateBitsPerSecond := 350000;
    FramerObject.SendConfiguration(Configuration);
    Encoder.Configure(Configuration);
    for FrameNumber := 6 to 11 do
    begin
      Frame := CreateTestFrame(FrameNumber);
      try
        Encoder.EncodeFrame(Frame, Framer);
      finally
        ClearCaptureFrame(Frame);
      end;
    end;
    Encoder.Drain(Framer);
    Pipeline.VideoTransportClosed;
    Check(Pipeline.Finished and not Pipeline.Failed,
      'Framed Media Foundation decode pipeline did not finish');
    Check((FrameCollector.Frames = 12) and
      (FrameCollector.LastTimestamp >= 198), Format(
      'Framed Media Foundation decode pipeline did not resume after ' +
      'bitrate reconfiguration (%d frames, timestamp %d)',
      [FrameCollector.Frames, FrameCollector.LastTimestamp]));
    WriteLn(Format('LetsAssist framed H.264 decode/reconfigure pipeline: OK ' +
      '(%d BGRA frames)', [FrameCollector.Frames]));
  finally
    Framer := nil;
    FramerObject := nil;
    WireSink := nil;
    Pipeline.Free;
    FrameSink := nil;
    Decoder := nil;
    Encoder := nil;
  end;
end;

procedure RunFramedWorkerPipeline;
var
  Backend: IScreenCapture;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: IVideoEncoder;
  Framer: IEncodedVideoPacketSink;
  FramerObject: TVideoPacketFramer;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  WireSink: TParsingVideoWireSink;
  WireSinkInterface: IVideoWireSink;
  Worker: TCaptureWorker;
begin
  Backend := TSyntheticVideoCapture.Create;
  Encoder := TWindowsMediaFoundationH264Encoder.Create;
  WireSink := TParsingVideoWireSink.Create;
  WireSinkInterface := WireSink;
  FramerObject := TVideoPacketFramer.Create(WireSinkInterface);
  Framer := FramerObject;
  ConfigurationSink := FramerObject;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, Framer, 10, 500000);
  PipelineInterface := Pipeline;
  Worker := TCaptureWorker.Create(Backend, PipelineInterface, 10, 3);
  try
    Worker.StartCapture;
    Sleep(550);
    Worker.StopAndWait;
    Statistics := Worker.Statistics;
    Check(Statistics.State = cwsStopped,
      'Framed H.264 capture worker did not stop cleanly');
    Check(WireSink.FConfigurations = 1,
      'Framed H.264 pipeline did not deliver one configuration');
    Check(WireSink.FFrames > 0,
      'Framed H.264 pipeline delivered no frames');
    Check(WireSink.FBytes > 0,
      'Framed H.264 pipeline delivered no payload bytes');
    Check(WireSink.FKeyFrames > 0,
      'Framed H.264 pipeline delivered no key frame');
    Check(WireSink.FEndMessages = 1,
      'Framed H.264 pipeline did not deliver end of stream');
    WriteLn(Format('LetsAssist framed capture-to-H.264 pipeline: OK ' +
      '(%d wire frames, %d bytes)', [WireSink.FFrames, WireSink.FBytes]));
  finally
    Worker.Free;
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    Framer := nil;
    FramerObject := nil;
    WireSinkInterface := nil;
    Encoder := nil;
    Backend := nil;
  end;
end;

procedure RunRealScreenWorkerPipeline;
var
  AutomaticEncoder: TFallbackVideoEncoder;
  Backend: IScreenCapture;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: IVideoEncoder;
  Framer: IEncodedVideoPacketSink;
  FramerObject: TVideoPacketFramer;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  AcceleratedBackend: Boolean;
  ActivityBrush: HBRUSH;
  ActivityDc: HDC;
  ActivityRect: TRect;
  ActivityStep: Integer;
  ActivityWindow: HWND;
  RequiredFrames: Cardinal;
  SessionNote: string;
  Statistics: TCaptureWorkerStatistics;
  WireSink: TParsingVideoWireSink;
  WireSinkInterface: IVideoWireSink;
  Worker: TCaptureWorker;
begin
  Backend := CreateWindowsScreenCapture;
  AutomaticEncoder := TFallbackVideoEncoder.Create(
    TWindowsMediaFoundationHardwareH264Encoder.Create,
    TWindowsMediaFoundationH264Encoder.Create);
  Encoder := AutomaticEncoder;
  WireSink := TParsingVideoWireSink.Create;
  WireSinkInterface := WireSink;
  FramerObject := TVideoPacketFramer.Create(WireSinkInterface);
  Framer := FramerObject;
  ConfigurationSink := FramerObject;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, Framer, 10, 2000000);
  PipelineInterface := Pipeline;
  Worker := TCaptureWorker.Create(Backend, PipelineInterface, 10, 3);
  try
    { Desktop Duplication only hands over a frame when the screen content
      actually changes, so on an idle desktop this test was measuring how busy
      the machine happened to be rather than whether capture works. It passed
      for weeks only because the development machine was in a Remote Desktop
      session, where Duplication is unavailable and the GDI fallback captures
      unconditionally; the first console run dropped it to 4 frames of the 8
      the accelerated path demands. Rather than lower a threshold that is worth
      keeping, the test now produces the changes it was always assuming. }
    ActivityWindow := CreateWindowEx(WS_EX_TOPMOST or WS_EX_TOOLWINDOW,
      'STATIC', 'LetsAssist capture activity', WS_POPUP or WS_VISIBLE,
      0, 0, 320, 200, 0, 0, HInstance, nil);
    if ActivityWindow = 0 then
      RaiseLastOSError;
    try
      Worker.StartCapture;
      for ActivityStep := 1 to 30 do
      begin
        ActivityDc := GetDC(ActivityWindow);
        if ActivityDc <> 0 then
        begin
          Windows.SetRect(ActivityRect, 0, 0, 320, 200);
          if (ActivityStep and 1) = 0 then
            ActivityBrush := CreateSolidBrush($00FFFFFF)
          else
            ActivityBrush := CreateSolidBrush($00202020);
          FillRect(ActivityDc, ActivityRect, ActivityBrush);
          DeleteObject(ActivityBrush);
          ReleaseDC(ActivityWindow, ActivityDc);
          GdiFlush;
        end;
        Sleep(50);
      end;
      Worker.StopAndWait;
    finally
      DestroyWindow(ActivityWindow);
    end;
    Statistics := Worker.Statistics;
    Check(Statistics.State = cwsStopped,
      'Real-screen H.264 worker did not stop cleanly: ' +
      Statistics.LastError);
    { Desktop Duplication is unavailable in a Remote Desktop session, so the
      factory falls back to GDI, which captures a high-resolution desktop
      appreciably more slowly. The pipeline assertions below still have to
      hold in both cases; only the rate expectation follows the backend that
      actually ran, and it is reported so a console run stays distinguishable
      from a Remote Desktop one. }
    AcceleratedBackend := Pos('Desktop Duplication', Statistics.BackendName) > 0;
    if AcceleratedBackend then
      RequiredFrames := 8
    else
      RequiredFrames := 3;
    Check(Statistics.CaptureErrors = 0,
      'Real-screen H.264 worker recorded a capture failure: ' +
      Statistics.LastError);
    Check(Statistics.FramesCaptured >= RequiredFrames, Format(
      'Real-screen H.264 worker captured too few frames (%d of %d required '
      + 'on %s)', [Statistics.FramesCaptured, RequiredFrames,
      Statistics.BackendName]));
    Check(WireSink.FConfigurations = 1,
      'Real-screen H.264 pipeline sent no configuration');
    Check(WireSink.FFrames > 0,
      'Real-screen Media Foundation encoder produced no H.264 frames');
    Check(WireSink.FEndMessages = 1,
      'Real-screen H.264 pipeline sent no end of stream');
    if AcceleratedBackend then
      SessionNote := 'accelerated capture'
    else
      SessionNote := 'Desktop Duplication unavailable in this session';
    WriteLn(Format('LetsAssist real-screen capture-to-H.264 pipeline: OK ' +
      '(%s, %s, %d captured, %d wire frames, %s)', [Statistics.BackendName,
      SessionNote, Statistics.FramesCaptured, WireSink.FFrames,
      Encoder.EncoderName]));
  finally
    Worker.Free;
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    Framer := nil;
    FramerObject := nil;
    WireSinkInterface := nil;
    Encoder := nil;
    Backend := nil;
  end;
end;

begin
  try
    RunH264BitstreamNormalization;
    RunHardwareEncodeDecodeProbe;
    RunHardwareAdapterEncodeDecode;
    RunAutomaticSoftwareFallback;
    RunRequestedNoOutputSoftwareFallback;
    RunLatestFrameNoOutputRecovery;
    RunSlowPrimarySoftwareFallback;
    RunLatestFrameEncoderWorker;
    RunMovingWindowSoftwareFallback;
    RunHardwareWorkerPipeline;
    Run;
    RunEncodeDecode;
    RunFramedEncodeDecode;
    RunWorkerPipeline;
    RunFramedWorkerPipeline;
    RunRealScreenWorkerPipeline;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
