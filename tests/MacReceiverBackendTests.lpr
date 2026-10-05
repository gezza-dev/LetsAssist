program MacReceiverBackendTests;
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads, SysUtils, Math, Dynlibs, LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf, LetsAssistFFmpegH264Encoder, MacVideoDecoder,
  LetsAssistVideoDecoderIntf, MacScreenCapture, LetsAssistRemoteInputIntf, LetsAssistCursorProtocol;
type
  TSink=class(TInterfacedObject,IEncodedVideoPacketSink,IDecodedVideoFrameSink)
    Decoder:IVideoDecoder;
    Packets,Frames,Keys:Integer;
    Width,Height:Cardinal;
    FrameRef:IDecodedVideoFrameSink;
    procedure ConsumePacket(const Packet:TEncodedVideoPacket);
    procedure ConsumeDecodedFrame(const Frame:TDecodedVideoFrame);
  end;
procedure Check(Value:Boolean;const Text:string);
begin if not Value then raise Exception.Create(Text);end;
procedure TSink.ConsumePacket(const Packet:TEncodedVideoPacket);
begin
  Inc(Packets);if vpfKeyFrame in Packet.Flags then Inc(Keys);
  Decoder.DecodePacket(Packet,FrameRef);
end;
procedure TSink.ConsumeDecodedFrame(const Frame:TDecodedVideoFrame);
var Index:SizeInt;
begin
  Inc(Frames);Check((Frame.Width=Width) and (Frame.Height=Height),'Decoded geometry');
  { Gray patches expose range/matrix faults without font antialiasing. }
  Index:=120*Frame.Stride+160*4;
  Check(Abs(Integer(Frame.Pixels[Index])-128)<=5,'Neutral gray level');
  Check(Abs(Integer(Frame.Pixels[Index])-Integer(Frame.Pixels[Index+2]))<=2,'Neutral gray chroma');
end;
var Native:TMacCaptureAccess;Displays:TMacCaptureDisplays;Injector:IRemoteInputInjector;
    Capture:IScreenCapture;Frame:TCaptureFrame;Encoder:IVideoEncoder;
    Sink:TSink;Packets:IEncodedVideoPacketSink;Config:TVideoEncoderConfiguration;
    Codec:TVideoCodec;I:Integer;Pump:IVideoEncoderOutputPump;
    Keys:IVideoEncoderKeyFrameControl;Rate:IVideoEncoderBitrateControl;Deadline,Started:QWord;
    CursorState,DecodedCursor:TRemoteCursorState;
    Event:TRemoteInputEvent;Mask:TFPUExceptionMask;Hevc:Boolean;ProbeDetail:string;
begin
  try
    Native:=TMacCaptureAccess.Create(ParamStr(1));
    try
      Displays:=Native.Displays;Check(Length(Displays)>0,'Native display enumeration');
      Check(Native.ReadCursor(Displays[0].ID,CursorState),'Native system cursor snapshot');
      DecodedCursor:=DecodeRemoteCursorState(EncodeRemoteCursorState(CursorState));
      Check(RemoteCursorStatesEqual(CursorState,DecodedCursor),'Native cursor must fit shared Windows wire protocol');
      WriteLn('PASS native cursor metrics and shared protocol round trip');
      Injector:=TMacRemoteInputInjector.Create(Native,Displays[0].ID);
      Event:=Default(TRemoteInputEvent);Event.Kind:=riekText;Event.CodePoint:=Ord('X');
      Injector.Inject(Event);Check(not Injector.IsEnabled,'Input must start disabled');
      Injector.SetEnabled(False);Injector:=nil;
      WriteLn('PASS display enumeration and disabled input gate (no desktop input injected)');
      Mask:=GetExceptionMask;
      Hevc:=TMacVideoDecoder.HardwareHevcEncoding(ParamStr(2),ProbeDetail);
      Check(GetExceptionMask=Mask,'HEVC capability probe must preserve Pascal floating point environment');
      Check(Hevc=(ProbeDetail=''),'HEVC probe must explain failure and clear successful output');
      WriteLn('Hardware HEVC capture: ',Hevc,' ',ProbeDetail);
      for Codec:=Low(TVideoCodec) to High(TVideoCodec) do begin
        if (Codec=vcHevc) and not Hevc then begin
          WriteLn('SKIP HEVC encoder: hardware unavailable; session must negotiate H.264');Continue;
        end;
        Encoder:=TFFmpegH264Encoder.Create(ParamStr(2),nil,False,Codec);
        Sink:=TSink.Create;Packets:=Sink;Sink.FrameRef:=Sink;
        Sink.Decoder:=TMacVideoDecoder.Create(ParamStr(2),False);
        if ParamStr(3)='--retina' then Config:=DefaultH264EncoderConfiguration(2304,1440,24,12000000)
        else Config:=DefaultH264EncoderConfiguration(320,240,24,2000000);Config.Codec:=Codec;
        Sink.Width:=Config.Width;Sink.Height:=Config.Height;
        Encoder.Configure(Config);Sink.Decoder.Configure(Config);
        Frame:=Default(TCaptureFrame);Frame.Width:=Config.Width;Frame.Height:=Config.Height;Frame.Stride:=Config.Width*4;
        SetLength(Frame.Pixels,Frame.Stride*Frame.Height);FillChar(Frame.Pixels[0],Length(Frame.Pixels),128);
        for I:=0 to Frame.Width*Frame.Height-1 do Frame.Pixels[I*4+3]:=255;
        Frame.TimestampMilliseconds:=1000;Mask:=GetExceptionMask;
        Started:=GetTickCount64;Encoder.EncodeFrame(Frame,Packets);
        Check(GetExceptionMask=Mask,'Encoder must preserve Pascal floating point environment');
        Check(Supports(Encoder,IVideoEncoderOutputPump,Pump),'Output pump');
        Deadline:=GetTickCount64+5000;
        repeat Pump.PumpOutput(Packets);Sleep(5);until (Sink.Frames>0) or (GetTickCount64>=Deadline);
        Check(Sink.Frames>0,'First frame must arrive without a second frame or drain');
        if ParamStr(3)='--retina' then Check(GetTickCount64-Started<2000,'Retina first frame latency');
        Check(Sink.Keys>0,'First frame must be a keyframe');
        if ParamStr(3)='--retina' then begin
          for I:=1 to 8 do begin
            Frame.Pixels[0]:=I*20;Frame.TimestampMilliseconds:=1000+I*42;
            Encoder.EncodeFrame(Frame,Packets);Deadline:=GetTickCount64+1000;
            repeat Pump.PumpOutput(Packets);Sleep(5);until (Sink.Frames=I+1) or (GetTickCount64>=Deadline);
            Check(Sink.Frames=I+1,'Each Retina desktop change must arrive without future frames or drain');
          end;
          WriteLn('PASS Retina ',Frame.Width,'x',Frame.Height,': nine individual updates without accumulating frames');
        end;
        Check(Supports(Encoder,IVideoEncoderKeyFrameControl,Keys),'Keyframe control');Keys.RequestKeyFrame;
        Check(Supports(Encoder,IVideoEncoderBitrateControl,Rate),'Bitrate control');Rate.SetTargetBitrate(1000000);
        Frame.TimestampMilliseconds:=2000;Encoder.EncodeFrame(Frame,Packets);Encoder.Drain(Packets);
        Check(Sink.Keys>=2,'Requested keyframe');if ParamStr(3)='--retina' then Check(Sink.Frames=10,'Retina frame count') else Check(Sink.Frames=2,'Frame count');
        Sink.Decoder.Reset;Sink.Decoder:=nil;Sink.FrameRef:=nil;Packets:=nil;
        Pump:=nil;Keys:=nil;Rate:=nil;Encoder:=nil;
        WriteLn('PASS codec ',Ord(Codec),': first frame, color/range, keyframe, bitrate, drain and FP state');
      end;
      if ParamStr(3)='--capture' then begin
        Check(Native.ScreenPermission(False),'Screen Recording permission required for live capture test');
        Capture:=TMacScreenCapture.Create(Native,Displays[0].ID,24);
        Capture.Start;Deadline:=GetTickCount64+5000;
        repeat if Capture.CaptureFrame(Frame) then Break;Sleep(10);until GetTickCount64>=Deadline;
        Check(Assigned(Frame.Surface),'Live native capture surface');
        WriteLn('PASS ScreenCaptureKit frame ',Frame.Width,'x',Frame.Height,' (not saved)');
        ClearCaptureFrame(Frame);Capture.Stop;Check(not Capture.IsActive,'Capture stop');Capture:=nil;
      end;
    finally Native.Free;end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
