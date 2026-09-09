program FallbackBitrateTests;
{$mode objfpc}{$H+}
{$interfaces com}
uses SysUtils, LetsAssistCaptureIntf, LetsAssistVideoEncoderIntf, LetsAssistFallbackVideoEncoder;
type
  TEncoder = class(TInterfacedObject, IVideoEncoder, IVideoEncoderBitrateControl)
    Rate: Cardinal; Fail, Configured, AcceptRate: Boolean;
    function EncoderName: string;
    procedure Configure(const C: TVideoEncoderConfiguration);
    procedure EncodeFrame(const F: TCaptureFrame; const S: IEncodedVideoPacketSink);
    procedure Drain(const S: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
    function SetTargetBitrate(R: Cardinal): Boolean;
  end;
function TEncoder.EncoderName: string;begin Result:='test';end;
procedure TEncoder.Configure(const C: TVideoEncoderConfiguration);begin Rate:=C.TargetBitrateBitsPerSecond;Configured:=True;end;
procedure TEncoder.EncodeFrame(const F: TCaptureFrame; const S: IEncodedVideoPacketSink);
begin if Fail then raise EVideoEncoder.Create('injected primary failure');end;
procedure TEncoder.Drain(const S: IEncodedVideoPacketSink);begin end;
procedure TEncoder.Reset;begin Configured:=False;end;
function TEncoder.IsConfigured: Boolean;begin Result:=Configured;end;
function TEncoder.SetTargetBitrate(R: Cardinal): Boolean;begin Result:=AcceptRate;if Result then Rate:=R;end;
var P,B: TEncoder; W: TFallbackVideoEncoder; E: IVideoEncoder; F: TCaptureFrame;
begin
  try
    P:=TEncoder.Create;B:=TEncoder.Create;P.Fail:=True;P.AcceptRate:=True;
    W:=TFallbackVideoEncoder.Create(P,B);E:=W;
    E.Configure(DefaultH264EncoderConfiguration(640,360,30,4000000));
    if not W.SetTargetBitrate(1000000) then raise Exception.Create('Rate control rejected');
    F:=Default(TCaptureFrame);E.EncodeFrame(F,nil);
    if not W.UsingFallback or (B.Rate<>1000000) then raise Exception.Create('Fallback lost current bitrate');
    E:=nil;
    P:=TEncoder.Create;B:=TEncoder.Create;P.Fail:=True;
    W:=TFallbackVideoEncoder.Create(P,B);E:=W;
    E.Configure(DefaultH264EncoderConfiguration(640,360,30,4000000));
    if W.SetTargetBitrate(1000000) then raise Exception.Create('Unsupported rate accepted');
    E.EncodeFrame(F,nil);
    if B.Rate<>4000000 then raise Exception.Create('Rejected rate changed fallback configuration');
    E:=nil;
    WriteLn('PASS accepted bitrate survives fallback; rejected bitrate preserves original configuration');
  except on X: Exception do begin WriteLn(X.Message);Halt(1);end;end;
end.
