unit MacGpuVideoPresenter;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses SysUtils, Classes, Dynlibs, Graphics, Types, LetsAssistVideoDecoderIntf,
  LetsAssistLatestVideoFrame, LetsAssistVideoReceiverControl;
type
  TMacGpuVideoStatistics=record
    Submitted,Replaced,Enqueued,Completed,Presented,Skipped:QWord;
    LastQueueMs,MaxQueueMs,LastPresentIntervalUs,MaxPresentIntervalUs:QWord;
    GpuTotalUs,MaxGpuUs:QWord;
    Active,Failed,Pending,InFlight:Cardinal;
  end;
  { Optional native diagnostic window; never used as session feedback. }
  TMacGpuVideoDiagnostics=record
    ElapsedUs,MailboxReplaced,DrawableUnavailable,ZeroTime,Shown:QWord;
    RenderStarted,GeometryChanges,VisibilityChanges,SourceChanges,LayoutCalls:QWord;
    RenderWaitTotalUs,RenderWaitMaxUs,DrawableWaitTotalUs,DrawableWaitMaxUs:QWord;
    PresentDelayTotalUs,PresentDelayMaxUs:QWord;
    IntervalCount,IntervalTotalUs,IntervalMaxUs:QWord;
    IntervalBins:array[0..7] of QWord;
    ViewX,ViewY,ViewWidth,ViewHeight,ContentsScale:Double;
    DrawableWidth,DrawableHeight,SourceWidth,SourceHeight:Double;
    TextureWidth,TextureHeight,ScaleX,ScaleY:Double;
    Visible,Reserved:Cardinal;
  end;
  { Native metadata-only graphic preserves TImage's exact DestRect and all
    original input/toolbar geometry. It owns no pixels and paints nothing. }
  TMacVideoGeometryGraphic=class(TGraphic)
  private FWidth,FHeight:Integer;
  protected
    procedure Draw(Canvas:TCanvas;const Rect:TRect);override;
    function GetEmpty:Boolean;override;
    function GetWidth:Integer;override;
    function GetHeight:Integer;override;
    function GetTransparent:Boolean;override;
    procedure SetWidth(Value:Integer);override;
    procedure SetHeight(Value:Integer);override;
    procedure SetTransparent(Value:Boolean);override;
  public
    procedure Assign(Source:TPersistent);override;
    procedure LoadFromStream(Stream:TStream);override;
    procedure SaveToStream(Stream:TStream);override;
  end;
  TMacGpuVideoPresenter=class(TInterfacedObject,IDecodedVideoFrameSink)
  private
    FLibrary:TLibHandle;
    FHandle:Pointer;
    FMailbox:IDecodedVideoFrameSink;
    FEnabled:LongInt;
    FLastLock:TRTLCriticalSection;
    FLastFrame:TDecodedVideoFrame;
    FFallbackDelivered:Boolean;
    FSubmit:function(Handle,Buffer:Pointer):LongInt;cdecl;
    FLayout:procedure(Handle:Pointer;X,Y,W,H:Double;Visible:Cardinal);cdecl;
    FReset:procedure(Handle:Pointer);cdecl;
    FStats:procedure(Handle:Pointer;out Stats:TMacGpuVideoStatistics);cdecl;
    FDiagnostics:function(Handle:Pointer;out Data:TMacGpuVideoDiagnostics;Capacity:Cardinal):LongInt;cdecl;
    FDestroy:function(Handle:Pointer):LongInt;cdecl;
  public
    constructor Create(const LibraryPath:string;Host:Pointer;const Mailbox:IDecodedVideoFrameSink);
    destructor Destroy;override;
    procedure ConsumeDecodedFrame(const Frame:TDecodedVideoFrame);
    function TryFallbackFrame(out Frame:TDecodedVideoFrame):Boolean;
    procedure Layout(const Rect:TRect;Visible:Boolean);
    procedure Reset;
    function Enabled:Boolean;
    function Statistics:TMacGpuVideoStatistics;
    function ReadDiagnostics(out Data:TMacGpuVideoDiagnostics):Boolean;
    function Feedback:TVideoPresentationFeedback;
  end;
implementation
uses MacVideoDecoder;
procedure TMacVideoGeometryGraphic.Draw(Canvas:TCanvas;const Rect:TRect);begin end;
function TMacVideoGeometryGraphic.GetEmpty:Boolean;begin Result:=(FWidth=0) or (FHeight=0);end;
function TMacVideoGeometryGraphic.GetWidth:Integer;begin Result:=FWidth;end;
function TMacVideoGeometryGraphic.GetHeight:Integer;begin Result:=FHeight;end;
function TMacVideoGeometryGraphic.GetTransparent:Boolean;begin Result:=True;end;
procedure TMacVideoGeometryGraphic.SetWidth(Value:Integer);begin FWidth:=Value;Changed(Self);end;
procedure TMacVideoGeometryGraphic.SetHeight(Value:Integer);begin FHeight:=Value;Changed(Self);end;
procedure TMacVideoGeometryGraphic.SetTransparent(Value:Boolean);begin end;
procedure TMacVideoGeometryGraphic.Assign(Source:TPersistent);
begin
 if Source is TMacVideoGeometryGraphic then begin
  FWidth:=TMacVideoGeometryGraphic(Source).Width;FHeight:=TMacVideoGeometryGraphic(Source).Height;Changed(Self);
 end else inherited Assign(Source);
end;
procedure TMacVideoGeometryGraphic.LoadFromStream(Stream:TStream);
begin raise EVideoDecoder.Create('Runtime GPU geometry cannot be loaded');end;
procedure TMacVideoGeometryGraphic.SaveToStream(Stream:TStream);
begin raise EVideoDecoder.Create('Runtime GPU geometry cannot be saved');end;
constructor TMacGpuVideoPresenter.Create(const LibraryPath:string;Host:Pointer;const Mailbox:IDecodedVideoFrameSink);
type TCreate=function(Host:Pointer;Error:PAnsiChar;Capacity:Cardinal):Pointer;cdecl;
var Open:TCreate;Error:array[0..511] of AnsiChar;
 function Symbol(const Name:string):Pointer;
 begin Result:=GetProcedureAddress(FLibrary,Name);if Result=nil then raise EVideoDecoder.Create('Missing GPU symbol: '+Name);end;
begin
 inherited Create;InitCriticalSection(FLastLock);FMailbox:=Mailbox;
 FLibrary:=LoadLibrary(LibraryPath);
 if FLibrary=NilHandle then raise EVideoDecoder.Create('Cannot load GPU presenter: '+GetLoadErrorStr);
 Pointer(Open):=Symbol('la_mac_gpu_video_create');Pointer(FSubmit):=Symbol('la_mac_gpu_video_submit');
 Pointer(FLayout):=Symbol('la_mac_gpu_video_layout');Pointer(FReset):=Symbol('la_mac_gpu_video_reset');
 Pointer(FStats):=Symbol('la_mac_gpu_video_stats');Pointer(FDestroy):=Symbol('la_mac_gpu_video_destroy');
 Pointer(FDiagnostics):=GetProcedureAddress(FLibrary,'la_mac_gpu_video_diagnostics');
 FillChar(Error,SizeOf(Error),0);FHandle:=Open(Host,@Error[0],SizeOf(Error));
 if FHandle=nil then raise EVideoDecoder.Create(string(PAnsiChar(@Error[0])));
 FEnabled:=1;
end;
destructor TMacGpuVideoPresenter.Destroy;
var Drained:Boolean;
begin
 InterlockedExchange(FEnabled,0);Drained:=True;
 if FHandle<>nil then Drained:=FDestroy(FHandle)<>0;
 FHandle:=nil;FMailbox:=nil;ClearDecodedVideoFrame(FLastFrame);DoneCriticalSection(FLastLock);
 { If the OS hasn't completed a drawable callback, keep its code mapped.
   Callback-owned native objects/buffers still release asynchronously. }
 if (FLibrary<>NilHandle) and Drained then UnloadLibrary(FLibrary)
 else if not Drained then WriteLn(StdErr,'GPU shutdown: OS presentation callback pending; native library pinned');
 inherited Destroy;
end;
function TMacGpuVideoPresenter.Enabled:Boolean;
begin Result:=InterlockedCompareExchange(FEnabled,0,0)<>0;end;
procedure TMacGpuVideoPresenter.ConsumeDecodedFrame(const Frame:TDecodedVideoFrame);
var Buffer:Pointer;
begin
 FMailbox.ConsumeDecodedFrame(Frame);
 EnterCriticalSection(FLastLock);
 try
  ClearDecodedVideoFrame(FLastFrame);FLastFrame:=Frame;
  if Length(Frame.Pixels)>0 then FLastFrame.Pixels:=Copy(Frame.Pixels);
  FFallbackDelivered:=False;
 finally LeaveCriticalSection(FLastLock);end;
 if not Enabled then Exit;
 Buffer:=MacDecodedPixelBuffer(Frame);
 if (Buffer=nil) or (FSubmit(FHandle,Buffer)=0) then begin
  if InterlockedExchange(FEnabled,0)<>0 then
    WriteLn(StdErr,'GPU viewer fallback: incompatible surface or renderer failure');
 end;
end;
function TMacGpuVideoPresenter.TryFallbackFrame(out Frame:TDecodedVideoFrame):Boolean;
begin
 Frame:=Default(TDecodedVideoFrame);Result:=False;
 if Enabled then Exit;
 EnterCriticalSection(FLastLock);
 try
  if not FFallbackDelivered and (Assigned(FLastFrame.Surface) or (Length(FLastFrame.Pixels)>0)) then begin
   Frame:=FLastFrame;if Length(Frame.Pixels)>0 then Frame.Pixels:=Copy(Frame.Pixels);
   FFallbackDelivered:=True;Result:=True;
  end;
 finally LeaveCriticalSection(FLastLock);end;
end;
procedure TMacGpuVideoPresenter.Layout(const Rect:TRect;Visible:Boolean);
begin FLayout(FHandle,Rect.Left,Rect.Top,Rect.Width,Rect.Height,Ord(Visible and Enabled));end;
procedure TMacGpuVideoPresenter.Reset;
begin
 FReset(FHandle);
 EnterCriticalSection(FLastLock);
 try ClearDecodedVideoFrame(FLastFrame);FFallbackDelivered:=False;
 finally LeaveCriticalSection(FLastLock);end;
 InterlockedExchange(FEnabled,1);
end;
function TMacGpuVideoPresenter.Statistics:TMacGpuVideoStatistics;
begin
 FStats(FHandle,Result);
 if Result.Failed<>0 then InterlockedExchange(FEnabled,0);
end;
function TMacGpuVideoPresenter.ReadDiagnostics(out Data:TMacGpuVideoDiagnostics):Boolean;
begin
 Data:=Default(TMacGpuVideoDiagnostics);Result:=False;
 if Assigned(FDiagnostics) then Result:=FDiagnostics(FHandle,Data,SizeOf(Data))<>0;
end;
function TMacGpuVideoPresenter.Feedback:TVideoPresentationFeedback;
var S:TMacGpuVideoStatistics;
begin
 S:=Statistics;Result:=Default(TVideoPresentationFeedback);Result.Active:=Enabled;
 Result.FramesPresented:=S.Presented;Result.FramesReplaced:=S.Replaced;
 Result.LastQueueAgeMilliseconds:=S.LastQueueMs;
end;
end.
