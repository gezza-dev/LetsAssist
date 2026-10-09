program MacGpuVideoFormTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Interfaces, Forms, Controls, ExtCtrls, SysUtils, Classes, Types, Graphics, CocoaAll, CocoaPrivate,
  MacVideoDecoder, MacGpuVideoPresenter, MacVideoForm, LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf, LetsAssistLatestVideoFrame;
type
  TFixtureProducer=class(TThread)
    Frame:TDecodedVideoFrame;
    Sink:IDecodedVideoFrameSink;
    Frames:QWord;
    procedure Execute;override;
  end;
  TFixtureSink=class(TInterfacedObject,IDecodedVideoFrameSink)
    Last:TDecodedVideoFrame;
    procedure ConsumeDecodedFrame(const Frame:TDecodedVideoFrame);
    destructor Destroy;override;
  end;
procedure TFixtureProducer.Execute;
var Origin,Next,Tick,Duration:QWord;
begin
 Duration:=20000;
 Origin:=GetTickCount64;Next:=Origin;
 while not Terminated and (GetTickCount64<Origin+Duration) do begin
  Tick:=GetTickCount64;
  if Tick>=Next then begin Sink.ConsumeDecodedFrame(Frame);Inc(Frames);Next:=Next+33;end
  else Sleep(1);
 end;
end;
procedure TFixtureSink.ConsumeDecodedFrame(const Frame:TDecodedVideoFrame);
begin ClearDecodedVideoFrame(Last);Last:=Frame;if Length(Frame.Pixels)>0 then Last.Pixels:=Copy(Frame.Pixels);end;
destructor TFixtureSink.Destroy;
begin ClearDecodedVideoFrame(Last);inherited Destroy;end;
procedure PumpGui;
begin
 Application.ProcessMessages;
 { ProcessMessages polls events with no wait. Drive the native run loop too,
   as Application.Run does, so Core Animation commits/presentation callbacks
   are serviced rather than starved by this CLI fixture's polling/Sleep loop. }
 NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.005));
end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
var Decoder:IVideoDecoder;Sink:IDecodedVideoFrameSink;Fixture:TFixtureSink;
    Stream:TFileStream;Codec,W,H,Size,Key:Cardinal;Pts:Int64;
    Config:TVideoEncoderConfiguration;Packet:TEncodedVideoPacket;
    V:TMacRemoteVideoForm;Latest:TLatestDecodedVideoFrame;Mailbox:IDecodedVideoFrameSink;
    SinkRef:IDecodedVideoFrameSink;Taken:TDecodedVideoFrame;Generation:QWord;
    Tick,Started,UiMs,Calls:QWord;Gpu:TMacGpuVideoStatistics;Diagnostic:TMacGpuVideoDiagnostics;
    ResetFrames:array[1..5] of TDecodedVideoFrame;FrameTotal:Integer;
    I,Ppi,Retry:Integer;R:TRect;Producer:TFixtureProducer;Fallback:TBytes;Stride:Cardinal;Compat:TDecodedVideoFrame;
procedure RunFixture;
begin
 try
  Check(ParamCount=3,'video library, GPU library, frame fixture required');
  NSApplication.sharedApplication.setActivationPolicy(NSApplicationActivationPolicyRegular);
  NSApplication.sharedApplication.activateIgnoringOtherApps(True);
  Fixture:=TFixtureSink.Create;Sink:=Fixture;
  Decoder:=TMacVideoDecoder.Create(ParamStr(1),True);
  Stream:=TFileStream.Create(ParamStr(3),fmOpenRead);
  try
   Stream.ReadBuffer(Codec,4);Stream.ReadBuffer(W,4);Stream.ReadBuffer(H,4);
   Config:=Default(TVideoEncoderConfiguration);Config.Codec:=TVideoCodec(Codec);Config.Width:=W;Config.Height:=H;
   Decoder.Configure(Config);FrameTotal:=0;
   while Stream.Position<Stream.Size do begin
    Stream.ReadBuffer(Size,4);Stream.ReadBuffer(Pts,8);Stream.ReadBuffer(Key,4);
    Packet:=Default(TEncodedVideoPacket);Packet.Codec:=Config.Codec;
    Packet.TimestampMilliseconds:=Pts;if Key<>0 then Include(Packet.Flags,vpfKeyFrame);
    SetLength(Packet.Data,Size);Stream.ReadBuffer(Packet.Data[0],Size);
    Decoder.DecodePacket(Packet,Sink);
    if Assigned(Fixture.Last.Surface) then begin
     Inc(FrameTotal);
     if FrameTotal<=5 then ResetFrames[FrameTotal]:=Fixture.Last;
     if FrameTotal=6 then Break;
    end;
   end;
  finally Stream.Free;end;
  Check((FrameTotal=6) and Assigned(Fixture.Last.Surface),'Missing distinct retained GPU frames');
   begin
   Check(MacDecodedPixelBuffer(Fixture.Last)<>nil,'GPU surface missing');
   Check(Length(Fixture.Last.Pixels)=0,'GPU decoder allocated Pascal pixels');
  end;
  Decoder.Reset;Decoder:=nil;
  Fixture.Last.Surface.Materialize(Fallback,Stride);
  Check((Stride=W*4) and (Length(Fallback)=SizeInt(W)*H*4),'Lease lost after decoder unload');
  Fallback:=nil;WriteLn('PASS Pascal: retained GPU lease survives decoder reset/unload; materialization works');
  Application.CreateForm(TMacRemoteVideoForm,V);
  Latest:=TLatestDecodedVideoFrame.Create;Mailbox:=Latest;
  try
   V.InitializeGpuVideo(ParamStr(2),Mailbox);
    begin
    Check(Assigned(V.GpuPresenter),'GPU renderer initialization failed');SinkRef:=V.GpuPresenter;
   end;
   SinkRef.ConsumeDecodedFrame(Fixture.Last);
   Check(Latest.TryTakeLatest(Taken,Generation),'Missing first mailbox frame');
   try V.DisplayFrame(Taken);finally ClearDecodedVideoFrame(Taken);end;
   for I:=1 to 20 do begin PumpGui;V.RefreshGpuVideo;Sleep(10);end;
    Check(V.ImageRemoteVideo.Picture.Graphic is TMacVideoGeometryGraphic,'GPU path created a bitmap');
   Check((V.ImageRemoteVideo.Picture.Width=W) and (V.ImageRemoteVideo.Picture.Height=H),'GPU metadata dimensions');
   for Ppi:=1 to 3 do begin
    V.AutoAdjustLayout(lapAutoAdjustForDPI,V.PixelsPerInch,Ppi*96,V.Width,V.Height);PumpGui;V.FormResize(nil);
    R:=V.ImageRemoteVideo.DestRect;Check((R.Width>0) and (R.Height>0),'Invalid logical GPU/input rectangle');
    V.ButtonFullScreenClick(nil);PumpGui;
    Check(V.ImageRemoteVideo.DestRect.Width>0,'Fullscreen geometry');
    V.CollapseButtonClick(nil);PumpGui;V.CollapseButtonClick(nil);
    V.ButtonFullScreenClick(nil);PumpGui;
   end;
   V.AutoAdjustLayout(lapAutoAdjustForDPI,V.PixelsPerInch,96,V.Width,V.Height);
   V.SetBounds(60,60,1000,700);V.FormResize(nil);
   V.QualityMonitorItem.Checked:=True;V.FormResize(nil);
   V.UpdateQualityMonitor(GetTickCount64,0,0,'HEVC','Not used','LAN','NO');
   V.CollapseButtonClick(nil);PumpGui;
   Check(V.QualityMonitorPanel.Visible,'Original monitor overlay is hidden');
    begin
    V.RefreshGpuVideo;
    Check(string(NSObject(V.PanelVideo.Handle).lclContentView.subviews.objectAtIndex(0).className.UTF8String)='LAVideoView',
      'LCL reordered GPU video above the original overlays');
   end;
   V.BringToFront;NSApplication.sharedApplication.activateIgnoringOtherApps(True);
   PumpGui;
   Started:=GetTickCount64;Calls:=0;UiMs:=0;
   Producer:=TFixtureProducer.Create(True);Producer.Frame:=Fixture.Last;Producer.Sink:=SinkRef;Producer.Start;
   try
    while not Producer.Finished do begin
     Tick:=GetTickCount64;
     if Latest.TryTakeLatest(Taken,Generation) then begin
      try V.DisplayFrame(Taken);finally ClearDecodedVideoFrame(Taken);end;
      Inc(UiMs,GetTickCount64-Tick);Inc(Calls);
     end;
     PumpGui;
      V.RefreshGpuVideo;
     Sleep(16);
    end;
    Producer.WaitFor;
    WriteLn('Metal synthetic ',GetTickCount64-Started,' ms: Metal=',True,' source frames=',Producer.Frames,' UI calls=',Calls,' UI total=',UiMs,' ms');
   finally Producer.Free;end;
    begin
    Gpu:=V.GpuPresenter.Statistics;
    Check((Gpu.Enqueued>0) and (Gpu.Completed>0) and (Gpu.Failed=0),'GPU did not render');
    Check(Gpu.Presented<=Gpu.Enqueued,'Enqueue incorrectly counted as presentation');
    Check(V.GpuPresenter.ReadDiagnostics(Diagnostic),'Optional diagnostics ABI unavailable or layout differs');
    Check((Diagnostic.SourceWidth=W) and (Diagnostic.SourceHeight=H),'Diagnostic source dimensions differ from decoded frame');
    Check((Diagnostic.ViewWidth>0) and (Diagnostic.ContentsScale>0),'Diagnostic geometry/scaling missing');
    WriteLn('PASS diagnostic ABI: ',SizeOf(Diagnostic),' bytes; source=',Diagnostic.SourceWidth:0:0,'x',Diagnostic.SourceHeight:0:0,
      ' mailbox/drawable unavailable/zero-time=',Diagnostic.MailboxReplaced,'/',Diagnostic.DrawableUnavailable,'/',Diagnostic.ZeroTime);
    Check(V.GpuPresenter.Statistics.Presented=Gpu.Presented,'Reading diagnostics altered presentation feedback');
    WriteLn('GPU enqueued/completed/presented=',Gpu.Enqueued,'/',Gpu.Completed,'/',Gpu.Presented,
      ' GPU average=',Gpu.GpuTotalUs div (Gpu.Completed+Ord(Gpu.Completed=0)),' us; queue max=',Gpu.MaxQueueMs,' ms');
   end;
   for I:=1 to 5 do begin
    { Match StopVideoReceive: retire the visible window before reuse. }
    V.Hide;V.ClearVideo;Latest.Clear;PumpGui;
     Check(V.GpuPresenter.Statistics.Presented=0,'Reset retained prior counters');
    SinkRef.ConsumeDecodedFrame(ResetFrames[I]);
    Check(Latest.TryTakeLatest(Taken,Generation),'Reconnection lost mailbox');
    try V.DisplayFrame(Taken);finally ClearDecodedVideoFrame(Taken);end;
    V.BringToFront;
    NSApplication.sharedApplication.activateIgnoringOtherApps(True);
    for Retry:=1 to 400 do begin
     PumpGui;V.RefreshGpuVideo;Sleep(5);
     { A real session continues its shared idle/static refresh traffic. A
       drawable dropped by WindowServer does not end video delivery. Keep
       checking actual presentation while supplying that same retained image. }
     if Retry mod 10=0 then begin
      SinkRef.ConsumeDecodedFrame(ResetFrames[I]);
      if Latest.TryTakeLatest(Taken,Generation) then begin
       try V.DisplayFrame(Taken);finally ClearDecodedVideoFrame(Taken);end;
      end;
     end;
     if V.GpuPresenter.Statistics.Presented>0 then Break;
    end;
     begin
     Gpu:=V.GpuPresenter.Statistics;
     WriteLn('Reset cycle ',I,': submitted/enqueued/completed/presented/skipped=',Gpu.Submitted,'/',Gpu.Enqueued,'/',Gpu.Completed,'/',Gpu.Presented,'/',Gpu.Skipped,
       ' active/failed/pending/in-flight=',Gpu.Active,'/',Gpu.Failed,'/',Gpu.Pending,'/',Gpu.InFlight,
       ' native window visible=',NSObject(V.PanelVideo.Handle).lclContentView.window.isVisible,
       ' application active=',NSApplication.sharedApplication.isActive,
       ' window key=',NSObject(V.PanelVideo.Handle).lclContentView.window.isKeyWindow,
       ' window main=',NSObject(V.PanelVideo.Handle).lclContentView.window.isMainWindow,
       ' host hidden=',NSObject(V.PanelVideo.Handle).lclContentView.isHidden,
       ' video rect=',V.ImageRemoteVideo.DestRect.Left,',',V.ImageRemoteVideo.DestRect.Top,',',V.ImageRemoteVideo.DestRect.Right,',',V.ImageRemoteVideo.DestRect.Bottom);
     Check(Gpu.Presented>0,'New session failed to present its first static image');
    end;
   end;
    begin
    Compat:=Fixture.Last;Compat.Surface:=nil;
    Fixture.Last.Surface.Materialize(Compat.Pixels,Compat.Stride);
    V.GpuPresenter.ConsumeDecodedFrame(Compat);
    Check(not V.GpuPresenter.Enabled,'Incompatible surface failed to disable GPU');
    Check(V.GpuPresenter.TryFallbackFrame(Taken),'Static fallback frame lost');
    try V.DisplayFrame(Taken);finally ClearDecodedVideoFrame(Taken);end;
    Check(V.ImageRemoteVideo.Picture.Graphic is TBitmap,'Fallback did not use the original bitmap renderer');
    Check(not V.GpuPresenter.TryFallbackFrame(Taken),'Idle fallback was delivered twice');
    ClearDecodedVideoFrame(Compat);V.ClearVideo;Latest.Clear;
    SinkRef.ConsumeDecodedFrame(Fixture.Last);
    Check(Latest.TryTakeLatest(Taken,Generation),'GPU did not recover on next session');
    try V.DisplayFrame(Taken);finally ClearDecodedVideoFrame(Taken);end;
    Check(V.GpuPresenter.Enabled,'GPU remained disabled after session reset');
    WriteLn('PASS fallback: incompatible CPU surface, static image retained, original bitmap path, next-session GPU recovery');
   end;
   WriteLn('PASS LCL: original form, Metal=',True,', 96/192/288 DPI, fullscreen/restore, toolbar, 5 reconnects');
  finally SinkRef:=nil;V.Free;Mailbox:=nil;end;
  for I:=1 to 5 do ClearDecodedVideoFrame(ResetFrames[I]);
  Sink:=nil;
 except on E:Exception do begin WriteLn(StdErr,E.Message);DumpExceptionBackTrace(StdErr);Halt(1);end;end;
end;
type
 TGuiRunner=class
  Timer:TTimer;
  procedure Run(Sender:TObject);
 end;
procedure TGuiRunner.Run(Sender:TObject);
begin
 Timer.Enabled:=False;
 RunFixture;
 Application.Terminate;
end;
var Runner:TGuiRunner;
begin
 Application.Initialize;Application.ShowMainForm:=False;
 NSApplication.sharedApplication.setActivationPolicy(NSApplicationActivationPolicyRegular);
 Runner:=TGuiRunner.Create;
 try
  Runner.Timer:=TTimer.Create(nil);Runner.Timer.Interval:=1;
  Runner.Timer.OnTimer:=@Runner.Run;Runner.Timer.Enabled:=True;
  Application.Run;
 finally Runner.Timer.Free;Runner.Free;end;
end.
