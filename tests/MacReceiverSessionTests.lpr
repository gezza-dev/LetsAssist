program MacReceiverSessionTests;
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads, SysUtils,
  {$IFDEF LETSASSIST_CODEC_SELECTION_TEST}LetsAssistSessionCodecSelection,{$ENDIF}
  Dynlibs, MacCaptureSurface, LetsAssistCaptureIntf, LetsAssistCrypto, LetsAssistSession,
  LetsAssistAsyncVideoDecoder,
  LetsAssistProtocol, LetsAssistVideoEncoderIntf, LetsAssistVideoDecoderIntf,
  LetsAssistVideoSessionPipeline, LetsAssistLatestVideoFrame, LetsAssistScreenSender,
  LetsAssistFFmpegH264Encoder, MacVideoDecoder, MacDeviceIdentity, MacFileCredential,
  MacSessionTransport, LetsAssistAutomaticSessionFlow
  , LetsAssistLog;

type
  TRateTrace=class(TObject,ILogger)
    Samples,ReadyReports,RateChanges,OutputCapacitySamples,InitialRefinementLogs:Integer;
    PacketTraces,TransportTraces:Integer;
    NativeCounterLogs,NativeTimingLogs:Integer;
    StaticTrainCompleted,InitialNativeRateConfirmed:Boolean;

    procedure Log(Level:TLogLevel;const Text:string);
  end;
procedure TRateTrace.Log(Level:TLogLevel;const Text:string);
begin
  if Pos('Video static refinement:',Text)=1 then begin
    if Pos('refresh frames 3, remaining 0',Text)>0 then StaticTrainCompleted:=True;
    WriteLn(Text);
  end;
  if Pos('Initial refinement completion:',Text)=1 then WriteLn(Text);
  if Pos('Initial video quality refinement:',Text)=1 then begin
    Inc(InitialRefinementLogs);WriteLn(Text);
  end;

  if Pos('VideoToolbox counters cumulative:',Text)=1 then begin
    if Pos('requested/accepted/limit=6000000/6000000/0',Text)>0 then InitialNativeRateConfirmed:=True;
    Inc(NativeCounterLogs);WriteLn(Text);
  end;
  if Pos('VideoToolbox timing cumulative:',Text)=1 then begin Inc(NativeTimingLogs);WriteLn(Text);end;
  if Pos('VideoToolbox packet:',Text)=1 then begin Inc(PacketTraces);WriteLn(Text);end;
  if Pos('Video transport:',Text)=1 then begin Inc(TransportTraces);WriteLn(Text);end;

  if Pos('Video output capacity:',Text)=1 then begin Inc(OutputCapacitySamples);WriteLn(Text);end;
  if Pos('Video latency:',Text)=1 then begin
    Inc(Samples);

  end;
  if (Pos('Video startup exploration:',Text)=1) and
    (Pos('receiver ready True',Text)>0) then Inc(ReadyReports);
  if (Pos('Video bitrate adapted:',Text)=1) or
    (Pos('Progressive video startup:',Text)=1) then Inc(RateChanges);
  if (Pos('Video latency:',Text)=1) or
    (Pos('Video startup exploration:',Text)=1) or (Pos('Progressive video startup:',Text)=1) then
    WriteLn(Text);
end;

type
  TPatternCapture=class(TInterfacedObject,IScreenCapture)
    Active:Boolean;
    Quiet:LongInt;LastTimestamp:QWord;
    FrameNumber:Cardinal;
    StaticFromStart:Boolean;
    function BackendName:string;
    procedure Start;
    procedure Stop;
    function IsActive:Boolean;
    function CaptureFrame(out Frame:TCaptureFrame):Boolean;
  end;
type
  TFaultEncoder=class(TInterfacedObject,IVideoEncoder)
    function EncoderName:string;
    procedure Configure(const C:TVideoEncoderConfiguration);
    procedure EncodeFrame(const F:TCaptureFrame;const S:IEncodedVideoPacketSink);
    procedure Drain(const S:IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured:Boolean;
  end;
function TFaultEncoder.EncoderName:string;begin Result:='Fixture failing encoder';end;
procedure TFaultEncoder.Configure(const C:TVideoEncoderConfiguration);begin end;
procedure TFaultEncoder.EncodeFrame(const F:TCaptureFrame;const S:IEncodedVideoPacketSink);
begin raise EVideoEncoder.Create('Fixture first picture failed');end;
procedure TFaultEncoder.Drain(const S:IEncodedVideoPacketSink);begin end;
procedure TFaultEncoder.Reset;begin end;
function TFaultEncoder.IsConfigured:Boolean;begin Result:=True;end;

var SurfaceFixture,SurfaceLibrary:TLibHandle;
  CreateSurface:function(W,H,Seed:Cardinal):Pointer;cdecl;
  ReleaseSurface:TMacSurfaceRelease;
  BgraSurface:TMacSurfaceBgra;

function TPatternCapture.BackendName:string;begin Result:='Synthetic receiver fixture';end;
procedure TPatternCapture.Start;begin Active:=True;end;
procedure TPatternCapture.Stop;begin Active:=False;end;
function TPatternCapture.IsActive:Boolean;begin Result:=Active;end;
function TPatternCapture.CaptureFrame(out Frame:TCaptureFrame):Boolean;
var I:Integer;
  Seed:Cardinal;Shade:Byte;
  NativeBuffer:Pointer;
begin
  Frame:=Default(TCaptureFrame);Result:=Active;if not Result then Exit;

  if InterlockedCompareExchange(Quiet,0,0)<>0 then begin Result:=False;Exit;end;

  Frame.Width:=320;Frame.Height:=240;
  if StaticFromStart then begin Frame.Width:=2304;Frame.Height:=1440;end;
  Frame.Stride:=Frame.Width*4;Frame.TimestampMilliseconds:=GetTickCount64;
  LastTimestamp:=Frame.TimestampMilliseconds;
  SetLength(Frame.Pixels,320*240*4);FillChar(Frame.Pixels[0],Length(Frame.Pixels),128);
  for I:=0 to 320*240-1 do Frame.Pixels[I*4+3]:=255;

  { Moving synthetic texture supplies useful traffic to startup exploration,
    rather than using a flat gray desktop as evidence of available bandwidth. }
  Inc(FrameNumber);Seed:=FrameNumber*73471+19349663;
  if StaticFromStart then begin Seed:=1;InterlockedExchange(Quiet,1);end;

  begin
    if SurfaceFixture=NilHandle then begin
      SurfaceFixture:=LoadLibrary(ParamStr(2)+'/libletsassist_surface_fixture.dylib');
      SurfaceLibrary:=LoadLibrary(ParamStr(2)+'/libletsassist_capture.dylib');
      Pointer(CreateSurface):=GetProcedureAddress(SurfaceFixture,'la_fixture_capture_surface');
      Pointer(ReleaseSurface):=GetProcedureAddress(SurfaceLibrary,'la_capture_surface_release');
      Pointer(BgraSurface):=GetProcedureAddress(SurfaceLibrary,'la_capture_surface_bgra');
      if not Assigned(CreateSurface) or not Assigned(ReleaseSurface) or not Assigned(BgraSurface) then
        raise Exception.Create('Synthetic capture fixture missing');
    end;
    NativeBuffer:=CreateSurface(Frame.Width,Frame.Height,Seed);
    if NativeBuffer=nil then raise Exception.Create('Synthetic capture buffer allocation');
    Frame.Pixels:=nil;
    Frame.Surface:=TMacCaptureSurface.Create(NativeBuffer,Frame.Width,Frame.Height,ReleaseSurface,BgraSurface);
    Exit;
  end;

  for I:=0 to 320*240-1 do begin
    Seed:=Seed xor (Seed shl 13);Seed:=Seed xor (Seed shr 17);Seed:=Seed xor (Seed shl 5);
    Shade:=Byte(Seed);Frame.Pixels[I*4]:=Shade;
    Frame.Pixels[I*4+1]:=Shade;Frame.Pixels[I*4+2]:=Shade;
  end;

end;
var Crypto:TOpaqueCryptoLibrary;Credential:TMacFileCredential;
  ST,CT:TMacSessionTransport;Server,Client:TSessionController;
  Flow:TAutomaticSessionFlow;Sender:TScreenSender;Capture:IScreenCapture;Encoder:IVideoEncoder;
  Decoder:IVideoDecoder;Async:TAsyncVideoDecoder;RecoveryRequests:QWord;Frames:IDecodedVideoFrameSink;Latest:TLatestDecodedVideoFrame;
  Pipeline:TSessionVideoReceivePipeline;Deadline:QWord;Password:string;Cycle:Integer;FailureObserved:Boolean;Codec:TVideoCodec;CodecFlags:QWord;ListenPort:Word;HevcAvailable:Boolean;
  Decoded,InitialDecoded:TDecodedVideoFrame;Generation:QWord;
  FirstStaticError,LastStaticError:Double;

  Trace:TRateTrace;Feedback:TVideoReceiverFeedback;NextFeedback,EndRateTest:QWord;

procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
{$IFDEF LETSASSIST_CODEC_SELECTION_TEST}
type TCodecFixture=class
 Session:TSessionController;Receiver:Boolean;Selection:TSessionCodecSelection;
 function Send(const Text:UTF8String):Boolean;
 procedure Apply(Profile:TVideoCodecProfile;Revision:Cardinal);
 function Query(out Revision:Cardinal;out ErrorText:string):Boolean;
 procedure Changed(Profile:TVideoCodecProfile);
 procedure Received(const Text:UTF8String);
 procedure Poll;
end;
var RC,AC:TCodecFixture;Switch:Integer;NextProfile:TVideoCodecProfile;FramesBefore:QWord;
function TCodecFixture.Send(const Text:UTF8String):Boolean;begin Result:=Session.SendVideoCodecMessage(Text);end;
procedure TCodecFixture.Apply(Profile:TVideoCodecProfile;Revision:Cardinal);
var NextCodec:TVideoCodec;
begin
 if CodecProfileCodec(Profile)=nvcHevc then NextCodec:=vcHevc else NextCodec:=vcH264;
 Sender.RequestEncoder(TFFmpegH264Encoder.Create(ParamStr(2)+'/libletsassist_video.dylib',Trace,False,NextCodec),NextCodec,Revision);
end;
function TCodecFixture.Query(out Revision:Cardinal;out ErrorText:string):Boolean;
begin Result:=Assigned(Sender);if Result then Result:=Sender.EncoderSelectionResult(Revision,ErrorText);end;
procedure TCodecFixture.Changed(Profile:TVideoCodecProfile);begin Session.ConfirmCodecProfile(Profile);end;
procedure TCodecFixture.Received(const Text:UTF8String);
begin
 Selection.Synchronize(Session.CodecSelectionNegotiated,Receiver,Session.AvailableCodecProfiles,Session.InitialCodecProfile);
 Selection.Receive(Text,GetTickCount64);
end;
procedure TCodecFixture.Poll;
begin
 Selection.Synchronize(Session.CodecSelectionNegotiated,Receiver,Session.AvailableCodecProfiles,Session.InitialCodecProfile);
 Selection.Poll(GetTickCount64);
end;
{$ENDIF}
procedure Pump;
begin
  ST.Pump;CT.Pump;Flow.Advance(Server);
  {$IFDEF LETSASSIST_CODEC_SELECTION_TEST}RC.Poll;AC.Poll;{$ENDIF}
  { Match the GUI owner: stop the producer as soon as the peer ends the session,
    rather than allowing it to keep sending during the next authentication. }
  if Sender<>nil then
    if Server.State=ssIdle then FreeAndNil(Sender) else Sender.Poll;
  { Match MainForm: a decoder queue discard requests an IDR from the sender. }
  if (Async<>nil) and (Sender<>nil) and (Async.Statistics.KeyFrameRequests>RecoveryRequests) then begin
    RecoveryRequests:=Async.Statistics.KeyFrameRequests;
    Sender.RequestKeyFrame;
  end;
  Sleep(2);
end;
function StaticFixtureError(const Frame:TDecodedVideoFrame):Double;
var Pixels:TBytes;Stride:Cardinal;X,Y,V:Cardinal;Count,Error:QWord;
begin
  if Assigned(Frame.Surface) then Frame.Surface.Materialize(Pixels,Stride)
  else begin Pixels:=Frame.Pixels;Stride:=Frame.Stride;end;
  Count:=0;Error:=0;Y:=0;
  while Y<Frame.Height do begin
    X:=0;
    while X<Frame.Width do begin
      V:=30+(X*120 div Frame.Width)+(Y*40 div Frame.Height);
      if (Y>Frame.Height div 4) and (Y<Frame.Height*3 div 4) and
         (X>Frame.Width div 4) and (X<Frame.Width*3 div 4) then begin
        V:=40;if (Y mod 32<12) and (X mod 11<4) then V:=210;
      end;
      V:=(V-16)*255 div 219;
      Inc(Error,Abs(Integer(Pixels[Y*Stride+X*4])-Integer(V)));Inc(Count);
      Inc(X,3);
    end;
    Inc(Y,3);
  end;
  Result:=Error/Count;
end;

procedure WaitState(Session:TSessionController;State:TSessionState);
begin
  Deadline:=GetTickCount64+15000;
  repeat Pump;if Session.State=State then Exit;until GetTickCount64>=Deadline;
  raise Exception.Create('Session timeout: '+SessionStateName(Session.State));
end;
begin
  try
    Trace:=TRateTrace.Create;
    Crypto:=TOpaqueCryptoLibrary.Create(ParamStr(1)+'/libletsassist_crypto.dylib');
    Credential:=EnsureMacDeviceIdentity(ParamStr(3),Crypto);
    ST:=TMacSessionTransport.Create(nil,ParamStr(1)+'/libmsquic.dylib',Credential,True);
    CT:=TMacSessionTransport.Create(nil,ParamStr(1)+'/libmsquic.dylib',nil);
    CodecFlags:=LETSASSIST_CAPABILITY_VIDEO_CODEC_H264;

    CodecFlags:=CodecFlags or LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY;

    {$IFDEF LETSASSIST_CODEC_SELECTION_TEST}
    CodecFlags:=CodecFlags or LETSASSIST_CAPABILITY_VIDEO_CODEC_SELECTION or LETSASSIST_CAPABILITY_VIDEO_PREFER_H264 or
      CodecProfileCapabilities([vcpH264Hardware,vcpHevcHardware]);
    {$ENDIF}
    HevcAvailable:=TMacVideoDecoder.HardwareHevcEncoding(ParamStr(2)+'/libletsassist_video.dylib');
    if HevcAvailable then
      CodecFlags:=CodecFlags or LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC;
    Server:=TSessionController.Create(ST,Trace,'Receiver fixture',Crypto,ST,nil,nil,HevcAvailable,HevcAvailable,nil,
      LETSASSIST_CAPABILITY_SCREEN_CAPTURE or CodecFlags);
    Client:=TSessionController.Create(CT,nil,'Viewer fixture',Crypto,CT,nil,nil,HevcAvailable,HevcAvailable,nil,
      LETSASSIST_CAPABILITY_SCREEN_VIEW or CodecFlags);
    {$IFDEF LETSASSIST_CODEC_SELECTION_TEST}
    Check(HevcAvailable,'Fixture requires both native codecs');
    Server.ConfigureCodecSelection([vcpH264Hardware,vcpHevcHardware],[vcpH264Hardware,vcpHevcHardware],True);
    Client.ConfigureCodecSelection([vcpH264Hardware,vcpHevcHardware],[vcpH264Hardware,vcpHevcHardware],False);
    RC:=TCodecFixture.Create;RC.Session:=Server;RC.Receiver:=True;
    AC:=TCodecFixture.Create;AC.Session:=Client;
    RC.Selection:=TSessionCodecSelection.Create(@RC.Send,@RC.Apply,@RC.Query,@RC.Changed,nil);
    AC.Selection:=TSessionCodecSelection.Create(@AC.Send,nil,nil,@AC.Changed,nil);
    Server.OnVideoCodecMessage:=@RC.Received;Client.OnVideoCodecMessage:=@AC.Received;
    {$ENDIF}
    Flow:=TAutomaticSessionFlow.Create;
    Codec:=vcH264;
    {$IFNDEF LETSASSIST_CODEC_SELECTION_TEST}if HevcAvailable then Codec:=vcHevc;{$ENDIF}
    WriteLn('Receiver reconnection fixture codec: ',Ord(Codec));
    { Five immediate native encoder reopenings, then a first-picture failure. }
    for Cycle:=1 to 6 do begin
      { Keep the five immediate reconnects on one port. The independent worker
        fault test must not depend on that listener's pending UDP teardown. }
      ListenPort:=45993;if Cycle=6 then ListenPort:=45994;
      Password:=Crypto.GenerateTemporaryPassword;Server.Listen(ListenPort,Password);
      Client.Connect('127.0.0.1',ListenPort);WaitState(Client,ssAwaitingPassword);
      Client.SupplyTemporaryPassword(Password);Password:='';WaitState(Client,ssReady);
      {$IFDEF LETSASSIST_CODEC_SELECTION_TEST}
      Check((Client.NegotiatedVideoCodec=nvcH264) and (Server.NegotiatedVideoCodec=nvcH264),'Conservative H264 default on each reconnect');
      {$ELSE}
      if HevcAvailable then Check(Client.NegotiatedVideoCodec=nvcHevc,'HEVC negotiation')
      else Check(Client.NegotiatedVideoCodec=nvcH264,'H.264 negotiation');
      {$ENDIF}
      Latest:=TLatestDecodedVideoFrame.Create;Frames:=Latest;
      Decoder:=TMacVideoDecoder.Create(ParamStr(2)+'/libletsassist_video.dylib',
        True);
      Async:=TAsyncVideoDecoder.Create(Decoder);Decoder:=Async;RecoveryRequests:=0;
      Pipeline:=TSessionVideoReceivePipeline.Create(Decoder,Frames,Codec{$IFDEF LETSASSIST_CODEC_SELECTION_TEST},True{$ENDIF});
      Client.SetVideoObserver(Pipeline);Client.AnnounceVideoReceiveReady;
      Deadline:=GetTickCount64+5000;
      repeat Pump;until Server.CanStartVideoSend or (GetTickCount64>=Deadline);
      Check(Server.CanStartVideoSend,'Decoder readiness gate');
      Capture:=TPatternCapture.Create;
      TPatternCapture(Capture as TPatternCapture).StaticFromStart:=Cycle=2;
      if Cycle=2 then begin Trace.InitialRefinementLogs:=0;Trace.RateChanges:=0;Trace.StaticTrainCompleted:=False;Trace.InitialNativeRateConfirmed:=False;end;
      if Cycle=6 then Encoder:=TFaultEncoder.Create
      else Encoder:=TFFmpegH264Encoder.Create(ParamStr(2)+'/libletsassist_video.dylib',Trace,False,Codec);
      Sender:=TScreenSender.Create(Server,Capture,Encoder,Codec
        ,Trace);
      if Cycle=6 then begin
        FailureObserved:=False;Deadline:=GetTickCount64+2000;
        repeat
          ST.Pump;CT.Pump;Sleep(2);
          try Sender.Poll;
          except on E:EVideoEncoder do begin
            Check(Pos('Fixture first picture failed',E.Message)>0,'Encoder failure reason lost');
            FailureObserved:=True;
          end;end;
        until FailureObserved or (GetTickCount64>=Deadline);
        Check(FailureObserved,'Owner must observe first-picture worker failure before six-second recovery');
        FreeAndNil(Sender);Capture:=nil;Encoder:=nil;
        Client.Disconnect('failure fixture complete');WaitState(Server,ssIdle);WaitState(Client,ssIdle);
        Client.SetVideoObserver(nil);FreeAndNil(Pipeline);Frames:=nil;Decoder:=nil;Async:=nil;
        WriteLn('PASS immediate sender fault reporting without another picture or keyframe request');
        Continue;
      end;
      Deadline:=GetTickCount64+10000;
      repeat Pump;Check(not Pipeline.Failed,Pipeline.ErrorDetail);until (Latest.Statistics.FramesReceived>0) or (GetTickCount64>=Deadline);
      Check(Latest.Statistics.FramesReceived>0,'First encoded frame across authenticated QUIC');

      InitialDecoded:=Default(TDecodedVideoFrame);
      if Cycle=2 then begin
        Check(Latest.TryTakeLatest(InitialDecoded,Generation),'First static image for quality comparison');
        Check(Trace.InitialNativeRateConfirmed,'First Retina picture did not use native accepted 6 Mbps target');
        FirstStaticError:=StaticFixtureError(InitialDecoded);
        EndRateTest:=GetTickCount64+8000;NextFeedback:=0;
        Feedback:=Default(TVideoReceiverFeedback);
        Feedback.DecodedFramesPerSecondTenths:=10;
        Feedback.DisplayedFramesPerSecondTenths:=10;
        repeat
          if GetTickCount64>=NextFeedback then begin
            Sender.ReceiverFeedback(Feedback);NextFeedback:=GetTickCount64+500;
          end;
          Pump;Check(not Pipeline.Failed,Pipeline.ErrorDetail);
        until GetTickCount64>=EndRateTest;
        Check(TPatternCapture(Capture as TPatternCapture).FrameNumber=1,
          'Initial static fixture unexpectedly generated desktop motion');
        Check(Trace.InitialRefinementLogs=1,'Initial static refinement must request exactly one train');
        Check(Trace.StaticTrainCompleted,'Retina static refinement did not finish three bounded submissions');
        WriteLn('Retina refinement decoded pictures=',Latest.Statistics.FramesReceived,'; input completion/drop is distinct from output');
        Check(Trace.RateChanges=0,'Initial refinement fabricated bandwidth evidence or raised bitrate');
        WriteLn('PASS Retina static refinement bounded completion across native encoder/QUIC/decoder without motion or bitrate growth');
      end;

      if Cycle=1 then begin
        Trace.Samples:=0;Trace.ReadyReports:=0;Trace.RateChanges:=0;Trace.OutputCapacitySamples:=0;
        EndRateTest:=GetTickCount64+11000;NextFeedback:=0;
        Feedback:=Default(TVideoReceiverFeedback);
        Feedback.DecodedFramesPerSecondTenths:=300;
        Feedback.DisplayedFramesPerSecondTenths:=300;
        repeat
          if GetTickCount64>=NextFeedback then begin
            Sender.ReceiverFeedback(Feedback);NextFeedback:=GetTickCount64+500;
          end;
          Pump;Check(not Pipeline.Failed,Pipeline.ErrorDetail);
        until GetTickCount64>=EndRateTest;

        Check(Trace.Samples>=2,'Missing adaptive telemetry samples');
        Check(Trace.OutputCapacitySamples>=2,'Actual output capacity was not wired to sender policy');
        Check(Trace.ReadyReports>0,'Receiver feedback never reached startup policy');
        Check(Trace.RateChanges>0,'Moving fixture never exercised live rate adaptation');
        WriteLn('PASS shared adaptive sender: samples=',Trace.Samples,
          ', ready reports=',Trace.ReadyReports,', rate changes=',Trace.RateChanges);

      end;

      if not Latest.TryTakeLatest(Decoded,Generation) then begin
        Check(Cycle=2,'Decoded surface mailbox delivery');Decoded:=InitialDecoded;
      end;
      if Cycle=2 then begin
        LastStaticError:=StaticFixtureError(Decoded);
        WriteLn('STATIC QUALITY mean absolute gray error first/final=',FirstStaticError:0:4,'/',LastStaticError:0:4,
          ' (synthetic Retina, initial 6 Mbps, no motion)');
      end;
      ClearDecodedVideoFrame(InitialDecoded);
      try
        Check(Assigned(Decoded.Surface) and (Length(Decoded.Pixels)=0),'Mac decoder must transfer owned surface');
        ValidateDecodedVideoFrame(Decoded);
        if Cycle=2 then Check((Decoded.Width=2304) and (Decoded.Height=1440),'Retina static decoded geometry')
        else Check((Decoded.Width=320) and (Decoded.Height=240),'Owned decoded geometry');
      finally ClearDecodedVideoFrame(Decoded);end;

      {$IFDEF LETSASSIST_CODEC_SELECTION_TEST}
      for Switch:=1 to 5 do begin
        if Odd(Switch) then NextProfile:=vcpHevcHardware else NextProfile:=vcpH264Hardware;
        FramesBefore:=Latest.Statistics.FramesReceived;
        Check(AC.Selection.Request(NextProfile,GetTickCount64),'Session menu codec request');
        Deadline:=GetTickCount64+12000;
        repeat Pump;Check(not Pipeline.Failed,Pipeline.ErrorDetail);
        until (not AC.Selection.Pending and (Latest.Statistics.FramesReceived>FramesBefore)) or (GetTickCount64>=Deadline);
        Check(not AC.Selection.Pending,'First-keyframe codec confirmation timeout');
        Check((AC.Selection.Selected=NextProfile) and (RC.Selection.Selected=NextProfile),'Codec selected on both peers');
        Check((Server.State=ssReady) and (Client.State=ssReady),'Codec switch interrupted authentication/connection');
        Check(Client.NegotiatedVideoCodec=CodecProfileCodec(NextProfile),'Active codec state');
        Deadline:=GetTickCount64+3000;
        repeat Pump;Check(not Pipeline.Failed,Pipeline.ErrorDetail);
        until (Ord(Pipeline.CurrentCodec)=Ord(CodecProfileCodec(NextProfile))-1) or (GetTickCount64>=Deadline);
        Check(Ord(Pipeline.CurrentCodec)=Ord(CodecProfileCodec(NextProfile))-1,'Ordered receiver configuration boundary');
        WriteLn('PASS authenticated live codec switch cycle=',Cycle,' switch=',Switch,' profile=',CodecProfileName(NextProfile));
      end;
      {$ENDIF}

      if Cycle=1 then begin
        Check((Trace.NativeCounterLogs>0) and (Trace.NativeTimingLogs>0),
          'Missing native owner-thread diagnostic snapshots');
        Check((Trace.PacketTraces>0) and (Trace.TransportTraces>0),
          'Missing distinct packet and actual transport timing');
        InterlockedExchange(TPatternCapture(Capture as TPatternCapture).Quiet,1);
        Trace.NativeCounterLogs:=0;Trace.NativeTimingLogs:=0;
        Deadline:=GetTickCount64+6000;
        repeat Pump;Check(not Pipeline.Failed,Pipeline.ErrorDetail);until GetTickCount64>=Deadline;
        Check((Trace.NativeCounterLogs>0) and (Trace.NativeTimingLogs>0),
          'Native counters/timing must continue while capture is quiet');
        Check(Latest.Statistics.LastFrameTimestampMilliseconds>=
          TPatternCapture(Capture as TPatternCapture).LastTimestamp,
          Format('Last desktop update needed another capture: decoded=%d captured=%d frames=%d overflow=%d keyframe_requests=%d awaiting=%s',[Latest.Statistics.LastFrameTimestampMilliseconds, TPatternCapture(Capture as TPatternCapture).LastTimestamp, Latest.Statistics.FramesReceived, Async.Statistics.PacketsDroppedOnOverflow, Async.Statistics.KeyFrameRequests, BoolToStr(Async.AwaitingKeyFrame,True)]));

        begin
          Sender.RequestKeyFrame;
          Deadline:=GetTickCount64+3000;
          repeat Pump;Check(not Pipeline.Failed,Pipeline.ErrorDetail);
          until (Latest.Statistics.LastFrameTimestampMilliseconds>
            TPatternCapture(Capture as TPatternCapture).LastTimestamp+2000) or (GetTickCount64>=Deadline);
          Check(Latest.Statistics.LastFrameTimestampMilliseconds>
            TPatternCapture(Capture as TPatternCapture).LastTimestamp+2000,
            'Retained native surface refresh did not reach decoder without new capture');
          WriteLn('PASS explicit IDR/refresh of retained capture surface during static desktop');
        end;

        WriteLn('PASS six-second no-input QUIC/decode update and native diagnostics path=',
          'callback');
      end;

      Sender.RequestKeyFrame;
      Client.Disconnect('receiver fixture complete');WaitState(Server,ssIdle);
      FreeAndNil(Sender);Capture:=nil;Encoder:=nil;
      WaitState(Client,ssIdle);Client.SetVideoObserver(nil);FreeAndNil(Pipeline);Frames:=nil;Decoder:=nil;Async:=nil;
      WriteLn('PASS receive cycle ',Cycle,': OPAQUE, automatic admission, native encode/shared sender, QUIC, decode, abrupt stop');
    end;
    {$IFDEF LETSASSIST_CODEC_SELECTION_TEST}
    Server.OnVideoCodecMessage:=nil;Client.OnVideoCodecMessage:=nil;
    RC.Selection.Free;AC.Selection.Free;RC.Free;AC.Free;
    {$ENDIF}
    Flow.Free;Client.Free;Server.Free;CT.Free;ST.Free;Credential.Free;Crypto.Free;
    Trace.Free;
  except on E:Exception do begin WriteLn(StdErr,E.Message);DumpExceptionBackTrace(StdErr);Halt(1);end;end;
end.
