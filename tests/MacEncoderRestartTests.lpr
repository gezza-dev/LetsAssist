program MacEncoderRestartTests;
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads, SysUtils, Dynlibs, {$ifdef darwin}MacCaptureSurface,{$endif} LetsAssistCaptureIntf, LetsAssistCaptureWorker, LetsAssistVideoEncoderIntf,
  LetsAssistVideoDecoderIntf, LetsAssistFFmpegH264Encoder,
  LetsAssistVideoEncodingPipeline, LetsAssistVideoProtocol,
  LetsAssistVideoSessionPipeline, LetsAssistLatestVideoFrame,
  {$ifdef linux}LetsAssistNativeFFmpegDecoder; type TMacVideoDecoder=TNativeFFmpegDecoder;
  {$else}MacVideoDecoder;{$endif}
type
  TWire = class(TInterfacedObject, IVideoWireSink)
    Receiver: TSessionVideoReceivePipeline;
    Parser: TVideoStreamParser;
    Headers, Keys: Integer;
    FirstPicture: Boolean;
    Ended: Boolean;
    procedure ConsumeVideoWireData(const Data: TBytes);
  end;
var
  SurfaceLibrary, CaptureLibrary: TLibHandle;
  CreateSurface: function(W,H,Seed: Cardinal): Pointer; cdecl;
  ReleaseSurface: procedure(Buffer: Pointer); cdecl;
  BgraSurface: function(Buffer,Pixels: Pointer; Bytes: QWord; Stride: Cardinal;
    Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
  HevcDetail: string;
procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;
procedure CheckParameterSets(const Message: TVideoWireMessage);
var I, Offset, Kind: Integer; Found: set of Byte;
begin
  Found := []; I := 0;
  while I + 3 < Length(Message.Payload) do begin
    Offset := 0;
    if (Message.Payload[I] = 0) and (Message.Payload[I+1] = 0) then begin
      if Message.Payload[I+2] = 1 then Offset := 3
      else if (Message.Payload[I+2] = 0) and (Message.Payload[I+3] = 1) then Offset := 4;
    end;
    if (Offset > 0) and (I + Offset < Length(Message.Payload)) then begin
      if Message.Codec = vcH264 then Kind := Message.Payload[I+Offset] and 31
      else Kind := (Message.Payload[I+Offset] shr 1) and 63;
      Include(Found, Kind); Inc(I, Offset);
    end else Inc(I);
  end;
  if Message.Codec = vcH264 then
    Check((7 in Found) and (8 in Found) and (5 in Found), 'First H.264 picture lacks SPS/PPS/IDR')
  else Check((32 in Found) and (33 in Found) and (34 in Found) and
    ((19 in Found) or (20 in Found)), 'First HEVC picture lacks VPS/SPS/PPS/IDR');
end;
procedure TWire.ConsumeVideoWireData(const Data: TBytes);
var Message: TVideoWireMessage;
begin
  Parser.Append(Data);
  while Parser.TryRead(Message) do try
    if Message.MessageType = vwmtEndOfStream then Ended := True;
    if Message.MessageType = vwmtConfiguration then begin Inc(Headers); FirstPicture := True; end
    else if (Message.MessageType = vwmtFrame) and FirstPicture then begin
      Check(vwfKeyFrame in Message.Flags, 'Recreated encoder started with a dependent picture');
      CheckParameterSets(Message); Inc(Keys); FirstPicture := False;
    end;
  finally ClearVideoWireMessage(Message); end;
  Receiver.VideoTransportDataReceived(Data);
  Check(not Receiver.Failed, Receiver.ErrorDetail);
end;
procedure Run(Codec: TVideoCodec; Software:Boolean=False);
var
  Encoder: IVideoEncoder; Decoder: IVideoDecoder;
  Pump: IVideoEncoderOutputPump; Output: IEncodedVideoPacketSink;
  Latest: TLatestDecodedVideoFrame; Frames: IDecodedVideoFrameSink;
  ReceivePipeline: TSessionVideoReceivePipeline;
  Wire: TWire; WireRef: IVideoWireSink;
  Framer: TVideoPacketFramer; Config: IVideoEncoderConfigurationSink;
  Packets: IEncodedVideoPacketSink; Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineRef: ICaptureFrameSink; Frame: TCaptureFrame;
  Cycle, Before,RateHeaders: Integer; Deadline: QWord; NativeBuffer: Pointer;
  RateControl:IVideoEncoderRecoveryState;AppliedRate:Cardinal;
begin
  Encoder := TFFmpegH264Encoder.Create(ParamStr(1)+{$ifdef linux}'/libletsassist_video.so'{$else}'/libletsassist_video.dylib'{$endif}, nil, False, Codec, Software);
  Decoder := TMacVideoDecoder.Create(ParamStr(1)+{$ifdef linux}'/libletsassist_video.so'{$else}'/libletsassist_video.dylib'{$endif});
  Latest := TLatestDecodedVideoFrame.Create; Frames := Latest;
  ReceivePipeline := TSessionVideoReceivePipeline.Create(Decoder, Frames, Codec);
  Wire := TWire.Create; WireRef := Wire; Wire.Parser := TVideoStreamParser.Create;
  Wire.Receiver := ReceivePipeline;
  Framer := TVideoPacketFramer.Create(WireRef); Config := Framer; Packets := Framer;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder, Config, Packets, 60, 6000000, 1920, 1088, nil, Codec);
  PipelineRef := Pipeline;
  Output := Pipeline;
  Check(Supports(Encoder, IVideoEncoderOutputPump, Pump), 'Native encoder output pump unavailable');
  try
    for Cycle := 0 to 3 do begin
      if Cycle > 0 then Pipeline.RequestEncoderRestart;
      ClearCaptureFrame(Frame);
      Frame := Default(TCaptureFrame); Frame.Width := 320; Frame.Height := 240;
      if Cycle in [1,2] then begin Frame.Width := 640; Frame.Height := 480; end;
      Frame.Stride := Frame.Width * 4;
      {$ifdef linux}
      SetLength(Frame.Pixels,SizeInt(Frame.Stride)*Frame.Height);
      FillChar(Frame.Pixels[0],Length(Frame.Pixels),96);
      {$else}
      NativeBuffer := CreateSurface(Frame.Width, Frame.Height, 1);
      Check(NativeBuffer <> nil, 'Synthetic NV12 allocation failed');
      Frame.Surface := TMacCaptureSurface.Create(NativeBuffer, Frame.Width, Frame.Height, ReleaseSurface, BgraSurface);
      {$endif}
      Before := Latest.Statistics.FramesReceived;
      Frame.TimestampMilliseconds := GetTickCount64;
      Pipeline.ConsumeFrame(Frame);
      Deadline := GetTickCount64 + 5000;
      repeat
        Sleep(10); Pump.PumpOutput(Output);
      until (Latest.Statistics.FramesReceived > QWord(Before)) or (GetTickCount64 >= Deadline);
      Check(Latest.Statistics.FramesReceived > QWord(Before), 'Recreated encoder/decoder failed to show first picture');
      Check((Wire.Headers = Cycle + 1) and (Wire.Keys = Cycle + 1), 'Missing ordered configuration/IDR boundary');
      Check(not Wire.Ended, 'Restart sent EOS');
    end;
    Check(Pipeline.Statistics.ResolutionReconfigurations = 3, 'Restart counter omitted identical dimensions');
    {$ifdef linux}
    if not Software then begin
      RateHeaders:=Wire.Headers;Before:=Latest.Statistics.FramesReceived;
      Pipeline.RequestTargetBitrate(2500000);Deadline:=GetTickCount64+5000;
      repeat
        Frame.TimestampMilliseconds:=GetTickCount64;Pipeline.ConsumeFrame(Frame);
        Sleep(10);Pump.PumpOutput(Output);
      until ((Wire.Headers=RateHeaders+1) and (Latest.Statistics.FramesReceived>QWord(Before))) or
        (GetTickCount64>=Deadline);
      Check((Wire.Headers=RateHeaders+1) and (Wire.Keys=Wire.Headers),'VAAPI bitrate rejection did not recreate configuration/IDR');
      Check(Pipeline.Statistics.BitrateReconfigurations=1,'VAAPI rate change did not use shared reconfiguration');
      Check(Supports(Encoder,IVideoEncoderRecoveryState,RateControl) and RateControl.QueryAppliedBitrate(AppliedRate) and
        (AppliedRate=2500000),'VAAPI recreated with the wrong configured bitrate');RateControl:=nil;
      Check(not Wire.Ended,'VAAPI bitrate recovery sent intermediate EOS');
      WriteLn('PASS VAAPI codec=',Ord(Codec),': rejected live rate uses shared recreation, configured rate and ordered headers/IDR');
    end;
    {$endif}
    Pipeline.Finish;
    Check(not ReceivePipeline.Failed, ReceivePipeline.ErrorDetail);
    WriteLn('PASS native codec=', Ord(Codec), ': resize/same-size reset, parameter sets + IDR, ordered decoder recreation, no intermediate EOS');
  finally
    ClearCaptureFrame(Frame);
    Output := nil; Pump := nil; PipelineRef := nil; Config := nil; Packets := nil;
    Wire.Parser.Free; WireRef := nil; ReceivePipeline.Free; Frames := nil; Decoder := nil; Encoder := nil;
  end;
end;
begin
  try
    {$ifdef darwin}
    SurfaceLibrary := LoadLibrary(ParamStr(2));
    CaptureLibrary := LoadLibrary(ParamStr(1)+'/libletsassist_capture.dylib');
    Pointer(CreateSurface) := GetProcedureAddress(SurfaceLibrary, 'la_fixture_capture_surface');
    Pointer(ReleaseSurface) := GetProcedureAddress(CaptureLibrary, 'la_capture_surface_release');
    Pointer(BgraSurface) := GetProcedureAddress(CaptureLibrary, 'la_capture_surface_bgra');
    Check(Assigned(CreateSurface) and Assigned(ReleaseSurface) and Assigned(BgraSurface), 'Synthetic surface fixture unavailable');
    {$endif}
    {$ifdef linux}
    Run(vcH264,True);
    if TMacVideoDecoder.HardwareH264Encoding(ParamStr(1)+'/libletsassist_video.so',HevcDetail) then Run(vcH264)
    else WriteLn('SKIP H.264 hardware unavailable: ',HevcDetail);
    {$else}Run(vcH264);{$endif}
    if TMacVideoDecoder.HardwareHevcEncoding(ParamStr(1)+{$ifdef linux}'/libletsassist_video.so'{$else}'/libletsassist_video.dylib'{$endif}, HevcDetail) then
      Run(vcHevc)
    else WriteLn('SKIP HEVC hardware unavailable in this execution environment: ', HevcDetail);
    {$ifdef darwin}UnloadLibrary(SurfaceLibrary); UnloadLibrary(CaptureLibrary);{$endif}
  except on E: Exception do begin WriteLn(StdErr, E.Message); DumpExceptionBackTrace(StdErr); Halt(1); end; end;
end.
