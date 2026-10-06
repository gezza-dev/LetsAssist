unit MacScreenCapture;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses LetsAssistLog, LetsAssistDisplayPreference, SysUtils, Dynlibs, LetsAssistCaptureIntf, LetsAssistRemoteInputIntf, LetsAssistCursorProtocol;
type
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
  public
    constructor Create(const Path:string);
    function Symbol(const Name:string):Pointer;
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

  public
    constructor Create(ANative:TMacCaptureAccess;Display,Fps:Cardinal;ShowsCursor:Boolean=True;ExcludedWindow:Cardinal=0);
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
  { Accessibility prompting is asynchronous. False means not yet trusted,
    not a declined/dismissed dialog: opening a second URL here bypasses the
    system prompt's Open System Settings / Deny choice. }
  if Permission=mpAccessibility then begin
    if not InputPermission(False) then begin
      InputPermission(True);
      Exit(True); { Request dispatched, not a permission grant. }
    end;
  end else if Permission=mpScreenRecording then
    ScreenPermission(True);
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
var V:array[0..7] of Cardinal;
begin
  State:=Default(TRemoteCursorState);
  Result:=TRead(Symbol('la_cursor_read'))(Display,@V[0])<>0;
  if not Result then Exit;
  State.Visible:=V[0]<>0;State.NormalizedX:=V[1];State.NormalizedY:=V[2];
  State.Shape:=TRemoteCursorShape(V[3]);State.Width:=V[4];State.Height:=V[5];
  State.HotspotX:=V[6];State.HotspotY:=V[7];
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
constructor TMacScreenCapture.Create(ANative:TMacCaptureAccess;Display,Fps:Cardinal;ShowsCursor:Boolean;ExcludedWindow:Cardinal);
begin
  inherited Create;FNative:=ANative;FDisplay:=Display;FFps:=Fps;FShowsCursor:=ShowsCursor;FExcludedWindow:=ExcludedWindow;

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
end;
function TMacRemoteInputInjector.IsEnabled:Boolean;
begin Result:=FEnabled;end;
procedure TMacRemoteInputInjector.Inject(const Event:TRemoteInputEvent);
var Status:LongInt;
    Tick, Gap: QWord;
begin
  if not FEnabled then Exit;
  Status:=TInject(FNative.Symbol('la_input_inject'))(FHandle,Ord(Event.Kind),Ord(Event.Action),Ord(Event.Button),
    Event.NormalizedX,Event.NormalizedY,Event.WheelDelta,Event.HidUsagePage,Event.HidUsageId,Event.CodePoint);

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
var Mean: Double;
begin
  if (FInputCount <> 0) and Assigned(Logger) then
  begin
    Mean := 0; if FMoveGaps <> 0 then Mean := FMoveGapTotal / FMoveGaps;
    Logger.Log(llInfo, Format(
      'Input injection: events=%d moves=%d active-gaps=%d gap-mean-ms=%.3f gap-max-ms=%d same-ms-moves=%d',
      [FInputCount, FMoveCount, FMoveGaps, Mean, FMoveGapMax, FSameTickMoves]));
  end;
  FInputCount := 0; FMoveCount := 0; FMoveGaps := 0;
  FMoveGapTotal := 0; FMoveGapMax := 0; FSameTickMoves := 0;
end;

end.
