unit LetsAssistVideoEncoderIntf;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  SysUtils;

type
  TVideoCodec = (
    vcH264
  );

  TVideoPacketFlag = (
    vpfCodecConfiguration,
    vpfKeyFrame,
    vpfEndOfStream
  );
  TVideoPacketFlags = set of TVideoPacketFlag;

  TVideoEncoderConfiguration = record
    Codec: TVideoCodec;
    Width: Cardinal;
    Height: Cardinal;
    FramesPerSecondNumerator: Cardinal;
    FramesPerSecondDenominator: Cardinal;
    TargetBitrateBitsPerSecond: Cardinal;
  end;

  TEncodedVideoPacket = record
    Codec: TVideoCodec;
    Flags: TVideoPacketFlags;
    TimestampMilliseconds: QWord;
    DurationMilliseconds: Cardinal;
    Data: TBytes;
  end;

  IEncodedVideoPacketSink = interface
    ['{1EC57A45-2565-4715-B4DC-01859D69F8A5}']
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
  end;

  IVideoEncoderConfigurationSink = interface
    ['{74AF7B8E-6001-48EC-A1A7-301B93EF987B}']
    procedure SendConfiguration(
      const AConfiguration: TVideoEncoderConfiguration);
  end;

  IVideoEncoder = interface
    ['{3A351B28-D8A3-451B-9A4F-2DA366EFF69E}']
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

  EVideoEncoder = class(Exception);

procedure ClearEncodedVideoPacket(var APacket: TEncodedVideoPacket);
function DefaultH264EncoderConfiguration(AWidth, AHeight,
  AFramesPerSecond, ATargetBitrateBitsPerSecond: Cardinal):
  TVideoEncoderConfiguration;
procedure ValidateVideoEncoderConfiguration(
  const AConfiguration: TVideoEncoderConfiguration);

implementation

procedure ClearEncodedVideoPacket(var APacket: TEncodedVideoPacket);
begin
  if Length(APacket.Data) > 0 then
    FillChar(APacket.Data[0], Length(APacket.Data), 0);
  APacket.Codec := vcH264;
  APacket.Flags := [];
  APacket.TimestampMilliseconds := 0;
  APacket.DurationMilliseconds := 0;
  APacket.Data := nil;
end;

function DefaultH264EncoderConfiguration(AWidth, AHeight,
  AFramesPerSecond, ATargetBitrateBitsPerSecond: Cardinal):
  TVideoEncoderConfiguration;
begin
  Result := Default(TVideoEncoderConfiguration);
  Result.Codec := vcH264;
  Result.Width := AWidth;
  Result.Height := AHeight;
  Result.FramesPerSecondNumerator := AFramesPerSecond;
  Result.FramesPerSecondDenominator := 1;
  Result.TargetBitrateBitsPerSecond := ATargetBitrateBitsPerSecond;
  ValidateVideoEncoderConfiguration(Result);
end;

procedure ValidateVideoEncoderConfiguration(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  if (AConfiguration.Width = 0) or (AConfiguration.Height = 0) then
    raise EVideoEncoder.Create('Video dimensions must be non-zero');
  if ((AConfiguration.Width and 1) <> 0) or
    ((AConfiguration.Height and 1) <> 0) then
    raise EVideoEncoder.Create('H.264 video dimensions must be even');
  if (AConfiguration.FramesPerSecondNumerator = 0) or
    (AConfiguration.FramesPerSecondDenominator = 0) then
    raise EVideoEncoder.Create('Video frame rate must be non-zero');
  if AConfiguration.TargetBitrateBitsPerSecond = 0 then
    raise EVideoEncoder.Create('Video target bitrate must be non-zero');
end;

end.
