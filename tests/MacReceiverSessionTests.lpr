program MacReceiverSessionTests;
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads, SysUtils, LetsAssistCaptureIntf, LetsAssistCrypto, LetsAssistSession,
  LetsAssistProtocol, LetsAssistVideoEncoderIntf, LetsAssistVideoDecoderIntf,
  LetsAssistVideoSessionPipeline, LetsAssistLatestVideoFrame, LetsAssistScreenSender,
  LetsAssistFFmpegH264Encoder, MacVideoDecoder, MacDeviceIdentity, MacFileCredential,
  MacSessionTransport, LetsAssistAutomaticSessionFlow;
type
  TPatternCapture=class(TInterfacedObject,IScreenCapture)
    Active:Boolean;
    function BackendName:string;
    procedure Start;
    procedure Stop;
    function IsActive:Boolean;
    function CaptureFrame(out Frame:TCaptureFrame):Boolean;
  end;
function TPatternCapture.BackendName:string;begin Result:='Synthetic receiver fixture';end;
procedure TPatternCapture.Start;begin Active:=True;end;
procedure TPatternCapture.Stop;begin Active:=False;end;
function TPatternCapture.IsActive:Boolean;begin Result:=Active;end;
function TPatternCapture.CaptureFrame(out Frame:TCaptureFrame):Boolean;
var I:Integer;
begin
  Frame:=Default(TCaptureFrame);Result:=Active;if not Result then Exit;
  Frame.Width:=320;Frame.Height:=240;Frame.Stride:=1280;Frame.TimestampMilliseconds:=GetTickCount64;
  SetLength(Frame.Pixels,320*240*4);FillChar(Frame.Pixels[0],Length(Frame.Pixels),128);
  for I:=0 to 320*240-1 do Frame.Pixels[I*4+3]:=255;
end;
var Crypto:TOpaqueCryptoLibrary;Credential:TMacFileCredential;
  ST,CT:TMacSessionTransport;Server,Client:TSessionController;
  Flow:TAutomaticSessionFlow;Sender:TScreenSender;Capture:IScreenCapture;Encoder:IVideoEncoder;
  Decoder:IVideoDecoder;Frames:IDecodedVideoFrameSink;Latest:TLatestDecodedVideoFrame;
  Pipeline:TSessionVideoReceivePipeline;Deadline:QWord;Password:string;Cycle:Integer;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
procedure Pump;
begin ST.Pump;CT.Pump;Flow.Advance(Server);if Sender<>nil then Sender.Poll;Sleep(2);end;
procedure WaitState(Session:TSessionController;State:TSessionState);
begin
  Deadline:=GetTickCount64+15000;
  repeat Pump;if Session.State=State then Exit;until GetTickCount64>=Deadline;
  raise Exception.Create('Session timeout: '+SessionStateName(Session.State));
end;
begin
  try
    Crypto:=TOpaqueCryptoLibrary.Create(ParamStr(1)+'/libletsassist_crypto.dylib');
    Credential:=EnsureMacDeviceIdentity(ParamStr(3),Crypto);
    ST:=TMacSessionTransport.Create(nil,ParamStr(1)+'/libmsquic.dylib',Credential,True);
    CT:=TMacSessionTransport.Create(nil,ParamStr(1)+'/libmsquic.dylib',nil);
    Server:=TSessionController.Create(ST,nil,'Receiver fixture',Crypto,ST,nil,nil,False,False,nil,
      LETSASSIST_CAPABILITY_SCREEN_CAPTURE or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264);
    Client:=TSessionController.Create(CT,nil,'Viewer fixture',Crypto,CT,nil,nil,False,False,nil,
      LETSASSIST_CAPABILITY_SCREEN_VIEW or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264);
    Flow:=TAutomaticSessionFlow.Create;
    for Cycle:=1 to 2 do begin
      Password:=Crypto.GenerateTemporaryPassword;Server.Listen(45993,Password);
      Client.Connect('127.0.0.1',45993);WaitState(Client,ssAwaitingPassword);
      Client.SupplyTemporaryPassword(Password);Password:='';WaitState(Client,ssReady);
      Latest:=TLatestDecodedVideoFrame.Create;Frames:=Latest;
      Decoder:=TMacVideoDecoder.Create(ParamStr(2)+'/libletsassist_video.dylib',False);
      Pipeline:=TSessionVideoReceivePipeline.Create(Decoder,Frames,vcH264);
      Client.SetVideoObserver(Pipeline);Client.AnnounceVideoReceiveReady;
      Deadline:=GetTickCount64+5000;
      repeat Pump;until Server.CanStartVideoSend or (GetTickCount64>=Deadline);
      Check(Server.CanStartVideoSend,'Decoder readiness gate');
      Capture:=TPatternCapture.Create;
      Encoder:=TFFmpegH264Encoder.Create(ParamStr(2)+'/libletsassist_video.dylib');
      Sender:=TScreenSender.Create(Server,Capture,Encoder,vcH264);
      Deadline:=GetTickCount64+10000;
      repeat Pump;Check(not Pipeline.Failed,Pipeline.ErrorDetail);until (Latest.Statistics.FramesReceived>0) or (GetTickCount64>=Deadline);
      Check(Latest.Statistics.FramesReceived>0,'First encoded frame across authenticated QUIC');
      Sender.RequestKeyFrame;
      Client.Disconnect('receiver fixture complete');WaitState(Server,ssIdle);
      FreeAndNil(Sender);Capture:=nil;Encoder:=nil;
      WaitState(Client,ssIdle);Client.SetVideoObserver(nil);FreeAndNil(Pipeline);Frames:=nil;Decoder:=nil;
      WriteLn('PASS receive cycle ',Cycle,': OPAQUE, automatic admission, native encode/shared sender, QUIC, decode, abrupt stop');
    end;
    Flow.Free;Client.Free;Server.Free;CT.Free;ST.Free;Credential.Free;Crypto.Free;
  except on E:Exception do begin WriteLn(StdErr,E.Message);DumpExceptionBackTrace(StdErr);Halt(1);end;end;
end.
