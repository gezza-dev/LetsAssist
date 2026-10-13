unit LetsAssistVideoEncoderIntf;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  SysUtils;

type
  TVideoCodec = (
    vcH264,
    vcHevc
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

  { The capture owner may replace a stopped latest-frame backend. The stable
    outer encoder and wire stream retain their identity and sequence numbers. }
  IVideoEncoderReplacement = interface
    ['{5E4C43B8-4071-47D0-90F6-49C1705A5E01}']
    procedure ReplaceEncoder(const Encoder: IVideoEncoder);
  end;

  { Optional capability. A key frame is a normal encoder operation, not a
    reconfiguration: rebuilding the transform to obtain one stalls capture for
    hundreds of milliseconds. Encoders that can arm a key frame dynamically
    implement this so callers only fall back to reconfiguration when the
    platform genuinely cannot do it. }
  IVideoEncoderKeyFrameControl = interface
    ['{9F2A1C64-53B8-4E71-B0F5-6C1E7A9D24B3}']
    function RequestKeyFrame: Boolean;
  end;

  { Optional capability, same reasoning as the key-frame control: a bitrate
    change is a rate-control adjustment, not a reason to rebuild the encoder
    and restart the stream with a fresh sequence header. }
  IVideoEncoderBitrateControl = interface
    ['{2C4D8B17-6E90-4A35-8D1C-F5A72B930E64}']
    function SetTargetBitrate(ABitsPerSecond: Cardinal): Boolean;
  end;

  { Optional asynchronous output servicing, called only on the encoder's owner
    thread. Consume already available events without waiting for a new input or
    ending the stream. True is a scheduling hint that output is still pending;
    implementations must bound each call and must not submit duplicate frames. }
  IVideoEncoderOutputPump = interface
    ['{B102759E-956D-41AA-AE67-19DCE7B7C258}']
    function PumpOutput(const APacketSink: IEncodedVideoPacketSink): Boolean;
  end;

  { Optional callback notification. The backend synchronizes removal with any
    callback in flight. The callback only signals the owner's event: it must
    never encode, transmit, acquire application locks or retain the encoder. }
  TVideoOutputReady = procedure(Context: Pointer); cdecl;
  IVideoEncoderOutputNotification = interface
    ['{A99E181D-3E7C-48C5-A6C1-EEBEEFD8B249}']
    function SetOutputNotification(Callback: TVideoOutputReady;
      Context: Pointer): Boolean;
    procedure PumpReadyOutput(const Sink: IEncodedVideoPacketSink);
  end;

  { Optional asynchronous property status. A driver rejection discovered on
    the owner thread must use the pipeline's existing reconfiguration path. }
  IVideoEncoderRecoveryState = interface
    ['{EB2A35FA-9B2B-484F-8A51-7FCB54D787B3}']
    function NeedsReconfiguration: Boolean;
    function QueryAppliedBitrate(out BitsPerSecond: Cardinal): Boolean;
  end;

  { Completion includes a backend's explicit frame drop, which produces no
    packet. The native owner publishes a snapshot; callers never read driver
    state from the capture/GUI threads. False means this capability is unknown. }
  IVideoEncoderInputCompletion = interface
    ['{40FE3682-5134-43A6-BEC6-7B232273A34A}']
    function QueryCompletedInput(out TimestampMilliseconds: QWord): Boolean;
  end;

  { Optional backend counters, read by the encoder owner only. GUI telemetry
    must use a worker snapshot, never access a native codec concurrently. }
  IVideoEncoderDropStatistics = interface
    ['{24C7CFD9-89B6-4811-BE9E-7E67FC8F4FB0}']
    function NativeDroppedFrames: QWord;
  end;

  { A software fallback can change the bitstream codec. The capture pipeline
    reads this before publishing its next ordered configuration. }
  IVideoEncoderFallbackControl = interface
    ['{62BA54AF-06D5-4D5B-BBEC-BE88391D8AE1}']
    function RequestFallback(const Reason:string):Boolean;
  end;

  IVideoEncoderCodecState = interface
    ['{A9A94C4B-2D92-48B3-A536-04B93745CC11}']
    function QueryActiveCodec(out Codec:TVideoCodec):Boolean;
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
