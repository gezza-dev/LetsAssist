program CaptureNotificationTests;
{$mode objfpc}{$H+}{$interfaces com}
uses {$IFDEF UNIX}cthreads,{$ENDIF}Classes,SysUtils,LetsAssistCaptureIntf,LetsAssistCaptureWorker;
type
  TEventCapture=class(TInterfacedObject,IScreenCapture,ICaptureFrameNotification)
    Lock:TRTLCriticalSection;
    Callback:TCaptureFrameReady;Context:Pointer;
    Active,Pending:LongInt;
    constructor Create;
    destructor Destroy;override;
    procedure Emit;
    function SetFrameNotification(C:TCaptureFrameReady;P:Pointer):Boolean;
    function BackendName:string;
    procedure Start;
    procedure Stop;
    function IsActive:Boolean;
    function CaptureFrame(out F:TCaptureFrame):Boolean;
  end;
  TSink=class(TInterfacedObject,ICaptureFrameSink,ICaptureFrameSinkMaintenance)
    Frames,Unavailable,Cleaned:LongInt;Last,MinimumGap:QWord;
    procedure ConsumeFrame(const F:TCaptureFrame);
    procedure CaptureUnavailable;
    procedure ReleaseCaptureFrames;
  end;
constructor TEventCapture.Create;
begin inherited Create;InitCriticalSection(Lock);end;
destructor TEventCapture.Destroy;
begin DoneCriticalSection(Lock);inherited Destroy;end;
procedure TEventCapture.Emit;
begin
  EnterCriticalSection(Lock);
  try InterlockedExchange(Pending,1);if Assigned(Callback) then Callback(Context);
  finally LeaveCriticalSection(Lock);end;
end;
function TEventCapture.SetFrameNotification(C:TCaptureFrameReady;P:Pointer):Boolean;
begin
  EnterCriticalSection(Lock);
  try Callback:=C;Context:=P;Result:=True;
  finally LeaveCriticalSection(Lock);end;
end;
function TEventCapture.BackendName:string;begin Result:='event fixture';end;
procedure TEventCapture.Start;begin InterlockedExchange(Active,1);end;
procedure TEventCapture.Stop;begin InterlockedExchange(Active,0);end;
function TEventCapture.IsActive:Boolean;begin Result:=InterlockedCompareExchange(Active,0,0)=1;end;
function TEventCapture.CaptureFrame(out F:TCaptureFrame):Boolean;
begin
  F:=Default(TCaptureFrame);Result:=InterlockedExchange(Pending,0)<>0;
  if not Result then Exit;
  F.Width:=16;F.Height:=16;F.Stride:=64;F.TimestampMilliseconds:=GetTickCount64;
  SetLength(F.Pixels,1024);
end;
procedure TSink.ConsumeFrame(const F:TCaptureFrame);
var NowTick,Gap:QWord;
begin
  NowTick:=GetTickCount64;
  if Last<>0 then begin Gap:=NowTick-Last;if (MinimumGap=0) or (Gap<MinimumGap) then MinimumGap:=Gap;end;
  Last:=NowTick;InterlockedIncrement(Frames);
end;
procedure TSink.CaptureUnavailable;begin InterlockedIncrement(Unavailable);end;
procedure TSink.ReleaseCaptureFrames;begin InterlockedIncrement(Cleaned);end;
var Capture:TEventCapture;Backend:IScreenCapture;Sink:TSink;Ref:ICaptureFrameSink;
  Worker:TCaptureWorker;Deadline,EmissionStart:QWord;I,Before,Run,FPS,Interval:Integer;
begin
  FPS:=30;if ParamCount>0 then FPS:=StrToInt(ParamStr(1));
  if not (FPS in [30,60]) then raise Exception.Create('Use 30 or 60 FPS');
  Interval:=(1000+FPS-1) div FPS;
  for Run:=1 to 5 do begin
    Capture:=TEventCapture.Create;Backend:=Capture;Sink:=TSink.Create;Ref:=Sink;
    Worker:=TCaptureWorker.Create(Backend,Ref,FPS);
    try
      Worker.StartCapture;Deadline:=GetTickCount64+1000;
      while not Capture.IsActive and (GetTickCount64<Deadline) do Sleep(1);
      if not Capture.IsActive then raise Exception.Create('Startup failed');
      EmissionStart:=GetTickCount64;
      for I:=1 to 120 do begin Capture.Emit;Sleep(2);end;
      Sleep(80);Before:=InterlockedCompareExchange(Sink.Frames,0,0);
      if (Before<5) or (Before>Integer((GetTickCount64-EmissionStart) div Interval)+2) or (Sink.MinimumGap<QWord(Interval-1)) then
        raise Exception.CreateFmt('Capture events bypassed pacing or were not serviced: fps=%d frames=%d minimum-gap=%d',[FPS,Before,Sink.MinimumGap]);
      Sleep(250);Before:=InterlockedCompareExchange(Sink.Unavailable,0,0);
      Worker.WakeCapture;Deadline:=GetTickCount64+160;
      while (InterlockedCompareExchange(Sink.Unavailable,0,0)=Before) and (GetTickCount64<Deadline) do Sleep(1);
      if InterlockedCompareExchange(Sink.Unavailable,0,0)=Before then
        raise Exception.Create('Refresh wake not serviced during no-input');
      Worker.StopAndWait(False);
      if (Worker.Statistics.State<>cwsStopped) or (Sink.Cleaned<>1) or Assigned(Capture.Callback) then
        raise Exception.Create('Notification remained registered at stop');
      Capture.Emit; { No callback to a destroyed worker event. }
    finally Worker.Free;Ref:=nil;Backend:=nil;end;
  end;
  WriteLn('FPS=',FPS,' interval-ms=',Interval,'; PASS capture notification: owner-thread delivery, minimum pacing, coalescing, no-input maintenance/refresh wake, synchronized removal, 5 cycles');
end.
