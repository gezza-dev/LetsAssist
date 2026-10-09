unit LetsAssistVideoDecoderIntf;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistVideoEncoderIntf,
  SysUtils;

type
  TVideoDecoderBackendKind = (vdbUnknown, vdbHardware, vdbSoftware);
  TVideoDecoderBackendInfo = record
    Configured: Boolean;
    Codec: TVideoCodec;
    Kind: TVideoDecoderBackendKind;
  end;
  { Optional diagnostics, read on the decoder owner thread and published by
    the async wrapper. It describes decoding, independently of rendering. }
  IVideoDecoderBackendState = interface
    ['{6CD1CC9B-C752-4055-8BB3-2DB520230B70}']
    function DecoderBackendInfo: TVideoDecoderBackendInfo;
  end;

  TVideoPixelFormat = (
    vpfBgra32
  );

  { Platform-neutral ownership for a decoded frame which remains on the GPU.
    Platform units may expose a private access interface in addition to this
    one. Materialize is the compatibility path used only if accelerated
    presentation is unavailable. }
  IDecodedVideoFrameSurface = interface
    ['{B7B59C07-71D8-4D6A-A112-CB4F8671DCA3}']
    function BackendName: string;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;

  TDecodedVideoFrame = record
    PixelFormat: TVideoPixelFormat;
    Width: Cardinal;
    Height: Cardinal;
    Stride: Cardinal;
    TimestampMilliseconds: QWord;
    Pixels: TBytes;
    Surface: IDecodedVideoFrameSurface;
  end;

  IDecodedVideoFrameSink = interface
    ['{066EC6C8-566A-4898-BAC9-96E5689BCE19}']
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
  end;

  IVideoDecoder = interface
    ['{BA8F9E2B-A580-4D94-BCC9-87C9F6F85E2F}']
    function DecoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure DecodePacket(const APacket: TEncodedVideoPacket;
      const AFrameSink: IDecodedVideoFrameSink);
    procedure Drain(const AFrameSink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

  EVideoDecoder = class(Exception);
  { The decoder has prepared a replacement backend but cannot reuse the old
    reference chain. The async owner drops queued deltas and requests an IDR. }
  EVideoDecoderRecoveryNeeded = class(EVideoDecoder);

procedure ClearDecodedVideoFrame(var AFrame: TDecodedVideoFrame);
procedure ValidateDecodedVideoFrame(const AFrame: TDecodedVideoFrame);
function DecoderMonitorName(const Info: TVideoDecoderBackendInfo): string;

implementation

function DecoderMonitorName(const Info: TVideoDecoderBackendInfo): string;
begin
  if not Info.Configured then Exit('--');
  if Info.Codec=vcHevc then Result:='H.265' else Result:='H.264';
  case Info.Kind of
    vdbHardware: Result:=Result+' hw';
    vdbSoftware: Result:=Result+' sw';
    else Result:=Result+' --';
  end;
end;

procedure ClearDecodedVideoFrame(var AFrame: TDecodedVideoFrame);
begin
  if Length(AFrame.Pixels) > 0 then
    FillChar(AFrame.Pixels[0], Length(AFrame.Pixels), 0);
  AFrame := Default(TDecodedVideoFrame);
end;

procedure ValidateDecodedVideoFrame(const AFrame: TDecodedVideoFrame);
var
  MinimumStride: QWord;
  RequiredBytes: QWord;
begin
  if (AFrame.Width = 0) or (AFrame.Height = 0) then
    raise EVideoDecoder.Create('Decoded video dimensions must be non-zero');
  if Assigned(AFrame.Surface) then
  begin
    if Length(AFrame.Pixels) <> 0 then
      raise EVideoDecoder.Create(
        'Decoded video frame cannot contain both pixels and a GPU surface');
    Exit;
  end;
  MinimumStride := QWord(AFrame.Width) * 4;
  if AFrame.Stride < MinimumStride then
    raise EVideoDecoder.Create('Decoded BGRA stride is too small');
  RequiredBytes := QWord(AFrame.Stride) * AFrame.Height;
  if RequiredBytes > High(SizeInt) then
    raise EVideoDecoder.Create('Decoded video frame is too large');
  if QWord(Length(AFrame.Pixels)) <> RequiredBytes then
    raise EVideoDecoder.Create('Decoded video byte count is invalid');
end;

end.
