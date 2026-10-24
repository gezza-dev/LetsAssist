unit MacScreenCapture;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses LetsAssistEventTiming, LetsAssistLog, LetsAssistDisplayPreference, SysUtils, Dynlibs, LetsAssistCaptureIntf, LetsAssistRemoteInputIntf, LetsAssistCursorProtocol;
type
  {$push}{$packrecords c}
  TMacCaptureTiming=record
    Count,TotalUs,MaxUs:QWord;
    Bins:array[0..7] of QWord;
  end;
  TMacCaptureDiagnostics=record
    ElapsedUs,CaptureId,Callbacks,Complete,Idle,Other,Invalid,
      SizeRejected,NoImage,Replaced,Acquired,Empty,Errors,Notifications,
      ConfigurationChanges,PtsInvalid,PtsNonmonotonic,
      DisplayInvalid,DisplayNonmonotonic:QWord;
    ArrivalGap,PtsGap,DisplayGap,DisplayLag,AcquireGap,LatestAge,
      AcquireCost:TMacCaptureTiming;
    LastArrivalUs,LastPtsUs,LastDisplayUs:QWord;
    PtsHostOffsetUs,PtsDisplayOffsetUs:Int64;
    SourceWidth,SourceHeight,TargetWidth,TargetHeight,Fps,QueueDepth:Cardinal;
    ScaleFactor,ContentScale:Double;
  end;
  {$pop}
  TMacPermission=(mpAccessibility,mpScreenRecording,mpFullDisk);
  TMacPermissionState=(mpsDisabled,mpsEnabled,mpsUnknown);
  TMacPermissionsSnapshot=array[TMacPermission] of TMacPermissionState;
  TReadMacPermissions=function:TMacPermissionsSnapshot of object;
  TOpenMacPermissionSettings=function(Permission:TMacPermission):Boolean of object;
  TMacCaptureDisplay=record
    ID,Width,Height:Cardinal;
    Left,Top:LongInt;
    Primary:Boolean;
  end;
  TMacCaptureDisplays=array of TMacCaptureDisplay;
  TMacCaptureAccess=class
  private
    FLibrary:TLibHandle;
    FScreenPermissionRequested:Boolean;
  public
    constructor Create(const Path:string);
    function Symbol(const Name:string):Pointer;
    function OptionalSymbol(const Name:string):Pointer;
    function ScreenPermission(Request:Boolean):Boolean;
    function InputPermission(Request:Boolean):Boolean;
    function PermissionsSnapshot:TMacPermissionsSnapshot;
    function OpenPermissionSettings(Permission:TMacPermission):Boolean;
    function Displays:TMacCaptureDisplays;
    function CaptureDisplays:TCaptureDisplayList;
    function ReadCursor(Display:Cardinal;out State:TRemoteCursorState):Boolean;
    function CursorDiagnostic:string;
  end;
  TMacScreenCapture=class(TInterfacedObject,IScreenCapture
    ,ICaptureOutputSizeControl,ICaptureFrameNotification)
  private
    FNative:TMacCaptureAccess;
    FHandle:Pointer;
    FDisplay,FFps,FExcludedWindow:Cardinal;
    FShowsCursor:Boolean;

    FLock:TRTLCriticalSection;
    FMaxWidth,FMaxHeight,FAppliedWidth,FAppliedHeight:Cardinal;
    FCallback:TCaptureFrameReady;
    FContext:Pointer;
    FLogger:ILogger;
    FNextDiagnostic:QWord;
    procedure LogCaptureDiagnostics;

  public
    constructor Create(ANative:TMacCaptureAccess;Display,Fps:Cardinal;ShowsCursor:Boolean=True;ExcludedWindow:Cardinal=0;Logger:ILogger=nil);
    destructor Destroy;override;
    function BackendName:string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out Frame:TCaptureFrame):Boolean;
    function IsActive:Boolean;

    function SetMaximumDimensions(Width,Height:Cardinal):Boolean;
    function SetFrameNotification(Callback:TCaptureFrameReady;Context:Pointer):Boolean;

  end;
  TMacRemoteInputInjector=class(TInterfacedObject,IRemoteInputInjector)
  private
    FNative:TMacCaptureAccess;
    FHandle:Pointer;
    FEnabled:Boolean;
    FArrivalTiming,FMoveArrivalTiming:TEventTimingAccumulator;

    FInputCount, FMoveCount, FMoveGaps, FLastMoveTick, FMoveGapTotal,
      FMoveGapMax, FSameTickMoves: QWord;

  public
    constructor Create(ANative:TMacCaptureAccess;Display:Cardinal);
    destructor Destroy;override;
    procedure SetTargetDisplay(Display:Cardinal);
    procedure SetEnabled(Value:Boolean);
    function IsEnabled:Boolean;
    procedure Inject(const Event:TRemoteInputEvent);

    procedure LogStatistics(Logger: LetsAssistLog.ILogger);

  end;
implementation
uses Math, LetsAssistCaptureActivity,MacCaptureSurface;
type
  TPermission=function(Request:LongInt):LongInt;cdecl;
  TDiskPermission=function:LongInt;cdecl;
  TDisplay=function(Index:Cardinal;out Left,Top:LongInt;out W,H:Cardinal;out Primary:LongInt):Cardinal;cdecl;
  TOpen=function(Display,Fps:Cardinal;ShowsCursor:LongInt;ExcludedWindow:Cardinal;out Handle:Pointer;Error:PChar;Capacity:Cardinal):LongInt;cdecl;
  TClose=procedure(Handle:Pointer);cdecl;
  TCopy=function(Handle,Pixels:Pointer;Bytes:QWord;out W,H,Stride:Cardinal;Error:PChar;Capacity:Cardinal):LongInt;cdecl;
  TInputOpen=function(Display:Cardinal):Pointer;cdecl;
  TEnable=procedure(Handle:Pointer;Value:LongInt);cdecl;
  TInject=function(Handle:Pointer;Kind,Action,Button,X,Y:Cardinal;Wheel:LongInt;Page,Usage,CodePoint:Cardinal):LongInt;cdecl;
constructor TMacCaptureAccess.Create(const Path:string);
begin
  inherited Create;FLibrary:=LoadLibrary(Path);
  if FLibrary=NilHandle then raise Exception.Create('Could not load the macOS capture library');
  { ScreenCaptureKit completion blocks can outlive a bounded stop. Keep their
    executable code loaded for the process lifetime, as for the Go bridge. }
end;
function TMacCaptureAccess.Symbol(const Name:string):Pointer;
begin
  Result:=GetProcedureAddress(FLibrary,Name);
  if Result=nil then raise Exception.Create('Missing macOS capture symbol: '+Name);
end;
function TMacCaptureAccess.OptionalSymbol(const Name:string):Pointer;
begin Result:=GetProcedureAddress(FLibrary,Name);end;
function TMacCaptureAccess.ScreenPermission(Request:Boolean):Boolean;
begin Result:=TPermission(Symbol('la_capture_permission'))(Ord(Request))<>0;end;
function TMacCaptureAccess.InputPermission(Request:Boolean):Boolean;
begin Result:=TPermission(Symbol('la_input_permission'))(Ord(Request))<>0;end;
function TMacCaptureAccess.PermissionsSnapshot:TMacPermissionsSnapshot;
var Disk:LongInt;
begin
  Result[mpAccessibility]:=mpsDisabled;if InputPermission(False) then Result[mpAccessibility]:=mpsEnabled;
  Result[mpScreenRecording]:=mpsDisabled;if ScreenPermission(False) then Result[mpScreenRecording]:=mpsEnabled;
  Disk:=TDiskPermission(Symbol('la_full_disk_permission'))();
  case Disk of
    0:Result[mpFullDisk]:=mpsDisabled;
    1:Result[mpFullDisk]:=mpsEnabled;
    else Result[mpFullDisk]:=mpsUnknown;
  end;
end;
function TMacCaptureAccess.OpenPermissionSettings(Permission:TMacPermission):Boolean;
begin
  { Passive accessibility checks already register this signed app on macOS.
    The explicit Settings action navigates directly, without the redundant
    AX prompt. Screen Recording needs Apple's request to populate its list:
    request only on the first explicit click in this process, never polling. }
  if (Permission=mpScreenRecording) and not FScreenPermissionRequested then begin
    if not ScreenPermission(False) then begin
      FScreenPermissionRequested:=True;
      ScreenPermission(True); { Not a grant; only macOS/the user can authorize. }
    end;
  end;
  Result:=TPermission(Symbol('la_open_permission_settings'))(Ord(Permission))<>0;
end;
function TMacCaptureAccess.Displays:TMacCaptureDisplays;
var D:TMacCaptureDisplay;I:Cardinal;Primary:LongInt;
begin
  Result:=nil;
  for I:=0 to 31 do begin
    D:=Default(TMacCaptureDisplay);
    D.ID:=TDisplay(Symbol('la_capture_display_info'))(I,D.Left,D.Top,D.Width,D.Height,Primary);
    if D.ID=0 then Break;
    D.Primary:=Primary<>0;
    SetLength(Result,Length(Result)+1);Result[High(Result)]:=D;
  end;
end;
function TMacCaptureAccess.CaptureDisplays:TCaptureDisplayList;
var Attached:TMacCaptureDisplays;I:Integer;
begin
  Attached:=Displays;Result:=nil;SetLength(Result,Length(Attached));
  for I:=0 to High(Attached) do begin
    Result[I].NativeId:=Attached[I].ID;Result[I].Primary:=Attached[I].Primary;
    Result[I].Region:=CreateCaptureRegion(Attached[I].Left,Attached[I].Top,
      Attached[I].Width,Attached[I].Height);
  end;
end;
function TMacCaptureAccess.ReadCursor(Display:Cardinal;out State:TRemoteCursorState):Boolean;
type TRead=function(Display:Cardinal;Values:Pointer):LongInt;cdecl;
  TImage=function(Pixels:Pointer;Capacity:Cardinal;Metrics:Pointer):LongInt;cdecl;
var V:array[0..7] of Cardinal; M:array[0..3] of Cardinal;
  Image:TImage;Count:LongInt;
begin
  State:=Default(TRemoteCursorState);
  Result:=TRead(Symbol('la_cursor_read'))(Display,@V[0])<>0;
  if not Result then Exit;
  State.Visible:=V[0]<>0;State.NormalizedX:=V[1];State.NormalizedY:=V[2];
  State.Shape:=TRemoteCursorShape(V[3]);State.Width:=V[4];State.Height:=V[5];
  State.HotspotX:=V[6];State.HotspotY:=V[7];
  Pointer(Image):=GetProcedureAddress(FLibrary,'la_cursor_image');
  if Assigned(Image) then begin
    SetLength(State.ImagePixels,REMOTE_CURSOR_MAX_IMAGE_DIMENSION*REMOTE_CURSOR_MAX_IMAGE_DIMENSION*4);
    Count:=Image(@State.ImagePixels[0],Length(State.ImagePixels),@M[0]);
    if (Count>0) and (Count<=Length(State.ImagePixels)) and
      (M[0]>0) and (M[0]<=REMOTE_CURSOR_MAX_IMAGE_DIMENSION) and
      (M[1]>0) and (M[1]<=REMOTE_CURSOR_MAX_IMAGE_DIMENSION) and
      (M[2]<M[0]) and (M[3]<M[1]) and (Count=M[0]*M[1]*4) then begin
      SetLength(State.ImagePixels,Count);
      State.ImageWidth:=M[0];State.ImageHeight:=M[1];
      State.ImageHotspotX:=M[2];State.ImageHotspotY:=M[3];
      State.ImageID:=CursorImageFingerprint(State);
    end else State.ImagePixels:=nil;
  end;
end;
function TMacCaptureAccess.CursorDiagnostic:string;
type TReadDiagnostic=function(Buffer:PChar;Capacity:Cardinal):LongInt;cdecl;
var ReadDiagnostic:TReadDiagnostic;Buffer:array[0..2047] of Char;
begin
  Result:='';
  Pointer(ReadDiagnostic):=GetProcedureAddress(FLibrary,'la_cursor_diagnostic');
  if not Assigned(ReadDiagnostic) then Exit;
  FillChar(Buffer,SizeOf(Buffer),0);
  if ReadDiagnostic(@Buffer[0],SizeOf(Buffer))<>0 then Result:=PChar(@Buffer[0]);
end;
constructor TMacScreenCapture.Create(ANative:TMacCaptureAccess;Display,Fps:Cardinal;ShowsCursor:Boolean;ExcludedWindow:Cardinal;Logger:ILogger);
begin
  inherited Create;FNative:=ANative;FDisplay:=Display;FFps:=Fps;FShowsCursor:=ShowsCursor;FExcludedWindow:=ExcludedWindow;
  FLogger:=Logger;

  InitCriticalSection(FLock);FMaxWidth:=8192;FMaxHeight:=8192;

end;
destructor TMacScreenCapture.Destroy;
begin Stop;
  DoneCriticalSection(FLock);
  inherited Destroy;end;
function TMacScreenCapture.BackendName:string;
begin
 Result:='ScreenCaptureKit';

end;
procedure TMacScreenCapture.Start;

type TSurfaceOpen=function(Display,Fps:Cardinal;Cursor:LongInt;Excluded,W,H:Cardinal;
  out Handle:Pointer;Error:PChar;Capacity:Cardinal):LongInt;cdecl;
var W,H:Cardinal;Status:LongInt;

  Error:array[0..511] of Char;Mask:TFPUExceptionMask;
begin
  if FHandle<>nil then Exit;
  FillChar(Error,SizeOf(Error),0);Mask:=GetExceptionMask;
  SetExceptionMask([exInvalidOp,exDenormalized,exZeroDivide,exOverflow,exUnderflow,exPrecision]);
  try

    begin
      EnterCriticalSection(FLock);
      try W:=FMaxWidth;H:=FMaxHeight;finally LeaveCriticalSection(FLock);end;
      Status:=TSurfaceOpen(FNative.Symbol('la_capture_open_surface'))(FDisplay,FFps,
        Ord(FShowsCursor),FExcludedWindow,W,H,FHandle,@Error[0],SizeOf(Error));
      if Status<>0 then raise Exception.Create(string(PChar(@Error[0])));
      FAppliedWidth:=W;FAppliedHeight:=H;
      FNextDiagnostic:=GetTickCount64+1000;
      SetFrameNotification(FCallback,FContext);
    end;
  finally SetExceptionMask(Mask);end;
end;
procedure TMacScreenCapture.Stop;
begin if FHandle<>nil then begin TClose(FNative.Symbol('la_capture_close'))(FHandle);FHandle:=nil;end;end;
function TMacScreenCapture.IsActive:Boolean;
begin Result:=FHandle<>nil;end;
function TMacScreenCapture.CaptureFrame(out Frame:TCaptureFrame):Boolean;

type TAcquire=function(Handle:Pointer;out Buffer:Pointer;out W,H:Cardinal;
  out Timestamp:QWord;out Idle:Cardinal;Error:PChar;Capacity:Cardinal):LongInt;cdecl;
  TSize=function(Handle:Pointer;W,H:Cardinal;Error:PChar;Capacity:Cardinal):LongInt;cdecl;
var Buffer:Pointer;W,H,Idle:Cardinal;

  Status:LongInt;Error:array[0..511] of Char;
begin
  Frame:=Default(TCaptureFrame);Result:=False;
  if FHandle=nil then Exit;
  FillChar(Error,SizeOf(Error),0);
  try
  begin
    EnterCriticalSection(FLock);
    try W:=FMaxWidth;H:=FMaxHeight;finally LeaveCriticalSection(FLock);end;
    if (W<>FAppliedWidth) or (H<>FAppliedHeight) then begin
      if TSize(FNative.Symbol('la_capture_surface_size'))(FHandle,W,H,@Error[0],SizeOf(Error))<>0 then
        raise Exception.Create(string(PChar(@Error[0])));
      FAppliedWidth:=W;FAppliedHeight:=H;
    end;
    Status:=TAcquire(FNative.Symbol('la_capture_surface_acquire'))(FHandle,Buffer,
      Frame.Width,Frame.Height,Frame.TimestampMilliseconds,Idle,@Error[0],SizeOf(Error));
    if Status<0 then raise Exception.Create(string(PChar(@Error[0])));
    Frame.Activity.Kind:=cakTimeout;
    if Status<>0 then Exit;
    Frame.Stride:=Frame.Width*4;Frame.PixelFormat:=cpfBgra32;
    Frame.Surface:=TMacCaptureSurface.Create(Buffer,Frame.Width,Frame.Height,
      TMacSurfaceRelease(FNative.Symbol('la_capture_surface_release')),
      TMacSurfaceBgra(FNative.Symbol('la_capture_surface_bgra')));
    Frame.Activity.Kind:=cakDesktop;Frame.Activity.Width:=Frame.Width;Frame.Activity.Height:=Frame.Height;
    Result:=True;Exit;
  end;
  finally
    { CaptureFrame runs on the capture worker; Stop/recreation is joined before
      this handle is destroyed. Never read it from the GUI/native callback. }
    try LogCaptureDiagnostics;
    except { Diagnostic failures must not mask a capture error or stop video. }end;
  end;
end;

procedure TMacScreenCapture.LogCaptureDiagnostics;
type TRead=function(Handle:Pointer;out Value:TMacCaptureDiagnostics;Capacity:Cardinal):LongInt;cdecl;
var Read:TRead;D:TMacCaptureDiagnostics;Tick:QWord;Prefix:string;
  function Timing(const V:TMacCaptureTiming):string;
  var Mean:Double;
  begin
    Mean:=0;if V.Count<>0 then Mean:=V.TotalUs/V.Count;
    Result:=Format('%d/%.1f/%d',[V.Count,Mean,V.MaxUs]);
  end;
  procedure Gap(const Name:string;const V:TMacCaptureTiming);
  begin
    FLogger.Log(llInfo,Prefix+Name+' n/mean/max-us '+Timing(V)+
      Format('; bins <=8.333/16.667/25/33.333/50/100/250/>250ms %d/%d/%d/%d/%d/%d/%d/%d',
        [V.Bins[0],V.Bins[1],V.Bins[2],V.Bins[3],V.Bins[4],V.Bins[5],V.Bins[6],V.Bins[7]]));
  end;
begin
  if not Assigned(FLogger) or (FHandle=nil) then Exit;
  Tick:=GetTickCount64;if Tick<FNextDiagnostic then Exit;
  FNextDiagnostic:=Tick+1000;
  Pointer(Read):=FNative.OptionalSymbol('la_capture_diagnostics');
  if not Assigned(Read) then Exit; { Validated older native runtimes remain usable. }
  D:=Default(TMacCaptureDiagnostics);
  if Read(FHandle,D,SizeOf(D))<>0 then Exit;
  Prefix:=Format('Capture native [%d]: ',[D.CaptureId]);
  FLogger.Log(llInfo,Prefix+Format('%d us; callbacks/complete/idle/other/invalid %d/%d/%d/%d/%d; '+
    'size-rejected/no-image/replaced %d/%d/%d; acquired/empty/errors/notify %d/%d/%d/%d; reconfig %d; '+
    'source %dx%d target %dx%d requested-fps %d pool %d scale/content %.3f/%.3f',
    [D.ElapsedUs,D.Callbacks,D.Complete,D.Idle,D.Other,D.Invalid,D.SizeRejected,D.NoImage,D.Replaced,
     D.Acquired,D.Empty,D.Errors,D.Notifications,D.ConfigurationChanges,
     D.SourceWidth,D.SourceHeight,D.TargetWidth,D.TargetHeight,D.Fps,D.QueueDepth,D.ScaleFactor,D.ContentScale]));
  Gap('arrival gap',D.ArrivalGap);Gap('PTS gap',D.PtsGap);Gap('display gap',D.DisplayGap);
  FLogger.Log(llInfo,Prefix+'display-to-callback/acquire-gap/callback-to-acquire/acquire-cost n/mean/max-us '+
    Timing(D.DisplayLag)+'; '+Timing(D.AcquireGap)+'; '+Timing(D.LatestAge)+'; '+Timing(D.AcquireCost));
  FLogger.Log(llInfo,Prefix+Format('last arrival/PTS/display-us %d/%d/%d; '+
    'PTS-host/PTS-display offsets-us %d/%d (clock observations only); '+
    'PTS-invalid/nonmonotonic display-invalid/nonmonotonic %d/%d %d/%d',
    [D.LastArrivalUs,D.LastPtsUs,D.LastDisplayUs,D.PtsHostOffsetUs,D.PtsDisplayOffsetUs,
     D.PtsInvalid,D.PtsNonmonotonic,D.DisplayInvalid,D.DisplayNonmonotonic]));
end;

function TMacScreenCapture.SetMaximumDimensions(Width,Height:Cardinal):Boolean;
begin
  Result:=True;
  if (Width<2) or (Height<2) or (Width>8192) or (Height>8192) then
    raise EArgumentOutOfRangeException.Create('Invalid capture output limits');
  EnterCriticalSection(FLock);
  try FMaxWidth:=Width;FMaxHeight:=Height;finally LeaveCriticalSection(FLock);end;
end;
function TMacScreenCapture.SetFrameNotification(Callback:TCaptureFrameReady;Context:Pointer):Boolean;
type TNotify=function(Handle:Pointer;Callback:TCaptureFrameReady;Context:Pointer):LongInt;cdecl;
begin
  Result:=True;
  FCallback:=Callback;FContext:=Context;
  if FHandle<>nil then
    Result:=TNotify(FNative.Symbol('la_capture_surface_notify'))(FHandle,Callback,Context)=0;
end;

constructor TMacRemoteInputInjector.Create(ANative:TMacCaptureAccess;Display:Cardinal);
begin
  inherited Create;FNative:=ANative;FHandle:=TInputOpen(FNative.Symbol('la_input_open'))(Display);
  if FHandle=nil then raise EOutOfMemory.Create('Could not create macOS input injector');
end;
destructor TMacRemoteInputInjector.Destroy;
begin if FHandle<>nil then TClose(FNative.Symbol('la_input_close'))(FHandle);inherited Destroy;end;
procedure TMacRemoteInputInjector.SetTargetDisplay(Display:Cardinal);
type TTarget=function(Handle:Pointer;Display:Cardinal):LongInt;cdecl;
begin
  if TTarget(FNative.Symbol('la_input_set_display'))(FHandle,Display)<>0 then
    raise Exception.Create('Capture display is unavailable');
end;
procedure TMacRemoteInputInjector.SetEnabled(Value:Boolean);
begin
  if Value and not FNative.InputPermission(False) then
    raise Exception.Create('Accessibility permission is required in macOS System Settings');
  TEnable(FNative.Symbol('la_input_enable'))(FHandle,Ord(Value));FEnabled:=Value;
  FLastMoveTick := 0;
  FArrivalTiming.Reset;FMoveArrivalTiming.Reset;
end;
function TMacRemoteInputInjector.IsEnabled:Boolean;
begin Result:=FEnabled;end;
procedure TMacRemoteInputInjector.Inject(const Event:TRemoteInputEvent);
var Status:LongInt;
    Tick, Gap, StartTick: QWord;
begin
  if not FEnabled then Exit;
  StartTick:=GetTickCount64;
  FArrivalTiming.Arrival(StartTick);
  if Event.Kind=riekPointerMove then FMoveArrivalTiming.Arrival(StartTick);
  try
    Status:=TInject(FNative.Symbol('la_input_inject'))(FHandle,Ord(Event.Kind),Ord(Event.Action),Ord(Event.Button),
      Event.NormalizedX,Event.NormalizedY,Event.WheelDelta,Event.HidUsagePage,Event.HidUsageId,Event.CodePoint);
  finally
    Tick:=GetTickCount64;FArrivalTiming.CallElapsed(StartTick,Tick);
    if Event.Kind=riekPointerMove then FMoveArrivalTiming.CallElapsed(StartTick,Tick);
  end;

  if Status >= 0 then
  begin
    Inc(FInputCount);
    if Event.Kind = riekPointerMove then
    begin
      Inc(FMoveCount); Tick := GetTickCount64;
      if FLastMoveTick <> 0 then
      begin
        Gap := Tick - FLastMoveTick;
        { Ignore idle pauses. Zero means two injections in the same ms;
          it is a burst indicator, not a precise submillisecond measurement. }
        if Gap <= 500 then
        begin
          Inc(FMoveGaps); Inc(FMoveGapTotal, Gap);
          if Gap > FMoveGapMax then FMoveGapMax := Gap;
          if Gap = 0 then Inc(FSameTickMoves);
        end;
      end;
      FLastMoveTick := Tick;
    end;
  end;

  if Status<0 then begin
    FEnabled:=False;
    if Status=-2 then raise Exception.Create('Capture display is unavailable');
    raise Exception.Create('macOS input permission was revoked');
  end;
end;

procedure TMacRemoteInputInjector.LogStatistics(Logger: LetsAssistLog.ILogger);
var Mean: Double;Arrival,Moves:TEventTimingWindow;
begin
  Arrival:=FArrivalTiming.Take;Moves:=FMoveArrivalTiming.Take;
  if Assigned(Logger) then try
    if Arrival.Events<>0 then Logger.Log(llInfo,EventTimingText('Input before native injection',Arrival));
    if Moves.Events<>0 then Logger.Log(llInfo,EventTimingText('Input moves before native injection',Moves));
  except { Diagnostic logger failures do not change input permission. } end;
  if (FInputCount <> 0) and Assigned(Logger) then
  begin
    Mean := 0; if FMoveGaps <> 0 then Mean := FMoveGapTotal / FMoveGaps;
    try Logger.Log(llInfo, Format(
      'Input injection: events=%d moves=%d active-gaps=%d gap-mean-ms=%.3f gap-max-ms=%d same-ms-moves=%d',
      [FInputCount, FMoveCount, FMoveGaps, Mean, FMoveGapMax, FSameTickMoves]));
    except { Logging must not abort an active input session. } end;
  end;
  FInputCount := 0; FMoveCount := 0; FMoveGaps := 0;
  FMoveGapTotal := 0; FMoveGapMax := 0; FSameTickMoves := 0;
end;

end.
