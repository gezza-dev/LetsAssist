program MacVideoSessionTests;
{$mode objfpc}{$H+}
{$interfaces corba}
uses cthreads, Classes, SysUtils, LetsAssistCrypto, LetsAssistProtocol,
  LetsAssistSession, LetsAssistTransportIntf, MacFileCredential, MacDeviceIdentity,
  MacSessionTransport, MacVideoDecoder, LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf, LetsAssistVideoProtocol, LetsAssistVideoSessionPipeline,
  LetsAssistLatestVideoFrame, LetsAssistAsyncVideoDecoder, LetsAssistRemoteInputIntf;
{$interfaces com}
type
  TTestInput = class(TInterfacedObject, IRemoteInputInjector)
    Enabled: Boolean;
    procedure SetEnabled(Value: Boolean);
    function IsEnabled: Boolean;
    procedure Inject(const Event: TRemoteInputEvent);
  end;
procedure TTestInput.SetEnabled(Value: Boolean);
begin Enabled:=Value; WriteLn('TEST_CONTROL=',Value); Flush(Output); end;
function TTestInput.IsEnabled: Boolean;
begin Result:=Enabled; end;
procedure TTestInput.Inject(const Event: TRemoteInputEvent);
begin
  { Loopback fixture only: record test events, never inject into this Mac. }
  if not Enabled then raise Exception.Create('Input without permission');
  WriteLn('TEST_INPUT kind=',Ord(Event.Kind),' action=',Ord(Event.Action),
    ' button=',Ord(Event.Button),' x=',Event.NormalizedX,' y=',Event.NormalizedY,
    ' wheel=',Event.WheelDelta,' hid=',Event.HidUsageId,' unicode=',Event.CodePoint);
  Flush(Output);
end;
var Crypto: TOpaqueCryptoLibrary; Credential: TMacFileCredential;
    ST, CT: TMacSessionTransport; Server, Client: TSessionController;
    Decoder, AsyncRef: IVideoDecoder; Async: TAsyncVideoDecoder;
    Sink: IDecodedVideoFrameSink; Latest: TLatestDecodedVideoFrame;
    Pipeline: TSessionVideoReceivePipeline; Wire: IVideoWireSink;
    FramerObject: TVideoPacketFramer; Framer: IEncodedVideoPacketSink;
    Packet: TEncodedVideoPacket; Configuration: TVideoEncoderConfiguration;
    Fixture: TFileStream; Frame: TDecodedVideoFrame;
    Generation, Deadline, StartTick, Pts, FrameCount: QWord;
    Bytes, Flags: Cardinal; Cycle, Cycles: Integer;
    Codec: TVideoCodec; Serve: Boolean; Password: string;
    TestInput: IRemoteInputInjector; Capabilities: TSessionCapabilities;
procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;
procedure Pump;
begin
  ST.Pump;
  if Serve and Server.CanGrantControl then Server.GrantControl;
  if Assigned(CT) then CT.Pump;
  if Assigned(Pipeline) then begin
    Check(not Pipeline.Failed,Pipeline.ErrorDetail);
    Check(Async.Statistics.LastError='',Async.Statistics.LastError);
  end;
  Sleep(2);
end;
procedure WaitState(Session: TSessionController; State: TSessionState);
var UntilTick: QWord;
begin
  UntilTick := GetTickCount64+15000;
  repeat Pump; if Session.State=State then Exit; until GetTickCount64>UntilTick;
  raise Exception.Create('Session timeout: '+SessionStateName(Session.State));
end;
begin
  try
    Check(ParamCount>=5,'Usage: runtime-dir video-runtime-dir data-dir fixture.packets port [--serve]');
    Serve := (ParamCount=6) and (ParamStr(6)='--serve');
    if Pos('hevc',ParamStr(4))>0 then Codec:=vcHevc else Codec:=vcH264;
    Crypto:=TOpaqueCryptoLibrary.Create(IncludeTrailingPathDelimiter(ParamStr(1))+'libletsassist_crypto.dylib');
    Credential:=EnsureMacDeviceIdentity(ParamStr(3),Crypto);
    ST:=TMacSessionTransport.Create(nil,IncludeTrailingPathDelimiter(ParamStr(1))+'libmsquic.dylib',Credential,True);
    Capabilities:=LETSASSIST_CAPABILITY_SCREEN_CAPTURE or
      LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC;
    if Serve then begin
      TestInput:=TTestInput.Create;
      Capabilities:=Capabilities or LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE;
    end;
    Server:=TSessionController.Create(ST,nil,'Local video test pattern',Crypto,ST,TestInput,nil,
      Codec=vcHevc,False,nil,Capabilities);
    Password:=Crypto.GenerateTemporaryPassword;
    Server.Listen(StrToInt(ParamStr(5)),Password);
    if Serve then begin WriteLn('TEST_PASSWORD=',Password); Flush(Output); end
    else begin
      CT:=TMacSessionTransport.Create(nil,IncludeTrailingPathDelimiter(ParamStr(1))+'libmsquic.dylib',nil);
      Client:=TSessionController.Create(CT,nil,'Test Mac viewer',Crypto,CT,nil,nil,False,
        Codec=vcHevc,nil,LETSASSIST_CAPABILITY_SCREEN_VIEW or
        LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC);
      Client.Connect('127.0.0.1',StrToInt(ParamStr(5)));
      WaitState(Client,ssAwaitingPassword);Client.SupplyTemporaryPassword(Password);
    end;
    Deadline:=GetTickCount64+120000;
    while not Server.CanGrantConsent and (GetTickCount64<Deadline) do Pump;
    Check(Server.CanGrantConsent,'Password/consent timeout'); Server.GrantConsent;
    if not Serve then begin
      WaitState(Client,ssReady);
      Decoder:=TMacVideoDecoder.Create(IncludeTrailingPathDelimiter(ParamStr(2))+'libletsassist_video.dylib',
        not ((ParamCount=6) and (ParamStr(6)='--software')));
      Async:=TAsyncVideoDecoder.Create(Decoder);AsyncRef:=Async;
      Latest:=TLatestDecodedVideoFrame.Create;Sink:=Latest;
      Pipeline:=TSessionVideoReceivePipeline.Create(AsyncRef,Sink,Codec);
      Client.SetVideoObserver(Pipeline);Client.AnnounceVideoReceiveReady;
    end;
    Deadline:=GetTickCount64+15000;
    while not Server.CanSendVideo and (GetTickCount64<Deadline) do Pump;
    Check(Server.CanSendVideo,'Peer video readiness timeout');
    Server.StartVideoSend;
    Wire:=TSessionVideoWireSink.Create(Server);
    FramerObject:=TVideoPacketFramer.Create(Wire);Framer:=FramerObject;
    Configuration:=DefaultH264EncoderConfiguration(640,360,24,1500000);
    Configuration.Codec:=Codec;FramerObject.SendConfiguration(Configuration);
    Fixture:=TFileStream.Create(ParamStr(4),fmOpenRead);
    try
      if Serve then Cycles:=120 else Cycles:=2;
      FrameCount:=0;StartTick:=GetTickCount64;
      for Cycle:=1 to Cycles do begin
        Fixture.Position:=0;
        if Cycle=2 then begin
          if not Serve then begin
            FreeAndNil(Fixture);
            Fixture:=TFileStream.Create(ChangeFileExt(ParamStr(4),'')+'-small.packets',fmOpenRead);
            Configuration.Width:=320;Configuration.Height:=180;
          end;
          FramerObject.SendConfiguration(Configuration);
        end;
        while Fixture.Position<Fixture.Size do begin
          Fixture.ReadBuffer(Bytes,4);Fixture.ReadBuffer(Flags,4);Fixture.ReadBuffer(Pts,8);
          Check((Bytes>0) and (Bytes<=32*1024*1024),'Invalid fixture packet');
          Packet:=Default(TEncodedVideoPacket);Packet.Codec:=Codec;
          Packet.TimestampMilliseconds:=FrameCount*1000 div 24;Packet.DurationMilliseconds:=42;
          if Flags<>0 then Packet.Flags:=[vpfKeyFrame];
          SetLength(Packet.Data,Bytes);Fixture.ReadBuffer(Packet.Data[0],Bytes);
          Framer.ConsumePacket(Packet);ClearEncodedVideoPacket(Packet);Inc(FrameCount);
          repeat Pump until GetTickCount64>=StartTick+FrameCount*1000 div 24;
          if Server.State<>ssReady then Break;
        end;
        if Server.State<>ssReady then Break;
      end;
    finally Fixture.Free; end;
    if Server.State=ssReady then begin
      Packet:=Default(TEncodedVideoPacket);Packet.Codec:=Codec;Packet.Flags:=[vpfEndOfStream];
      Framer.ConsumePacket(Packet);Server.FinishVideoSend;
    end;
    if not Serve then begin
      Deadline:=GetTickCount64+15000;
      while not Pipeline.Finished and (GetTickCount64<Deadline) do Pump;
      Check(Pipeline.Finished,'Framed stream did not finish');
      Check(Latest.Statistics.FramesReceived=FrameCount,Format('Decoded frame count differs: expected %d, got %d', [FrameCount,Latest.Statistics.FramesReceived]));
      Check(Latest.TryTakeLatest(Frame,Generation),'No decoded frame');
      Check((Frame.Width=320) and (Frame.Height=180),'Decoded size differs');
      { BGRA top-left red, top-right green, bottom-left blue (not mirrored). }
      Check((Frame.Pixels[(20*320+20)*4+2]>180) and
        (Frame.Pixels[(20*320+250)*4+1]>180) and
        (Frame.Pixels[(150*320+20)*4]>180),'Color channels/orientation differ');
      ClearDecodedVideoFrame(Frame);
      Client.SetVideoObserver(nil);Pipeline.Free;Pipeline:=nil;
      AsyncRef:=nil;Async:=nil;Decoder:=nil;Sink:=nil;Latest:=nil;
      Client.Disconnect('video test complete');WaitState(Server,ssIdle);WaitState(Client,ssIdle);
      Client.Free;CT.Free;
      WriteLn('PASS: authenticated QUIC video, native decode, reconfiguration, color/orientation, FIN and teardown; frames=',FrameCount);
    end;
    Framer:=nil;Wire:=nil;Server.Free;ST.Free;Credential.Free;Crypto.Free;
  except on E: Exception do begin WriteLn(StdErr,E.ClassName,': ',E.Message);
    DumpExceptionBackTrace(StdErr);
    Halt(1);end;end;
end.
