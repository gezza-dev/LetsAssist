unit LetsAssistVideoDecoderIntf;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistVideoEncoderIntf,
  SysUtils;

type
  TVideoPixelFormat = (
    vpfBgra32
  );

  TDecodedVideoFrame = record
    PixelFormat: TVideoPixelFormat;
    Width: Cardinal;
    Height: Cardinal;
    Stride: Cardinal;
    TimestampMilliseconds: QWord;
    Pixels: TBytes;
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

procedure ClearDecodedVideoFrame(var AFrame: TDecodedVideoFrame);
procedure ValidateDecodedVideoFrame(const AFrame: TDecodedVideoFrame);

implementation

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
