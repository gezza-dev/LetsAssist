unit MacScreenCapture;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses SysUtils, Dynlibs, LetsAssistCaptureIntf, LetsAssistRemoteInputIntf, LetsAssistCursorProtocol;
type
  TMacCaptureDisplay=record ID,Width,Height:Cardinal;end;
  TMacCaptureDisplays=array of TMacCaptureDisplay;
  TMacCaptureAccess=class
  private
    FLibrary:TLibHandle;
  public
    constructor Create(const Path:string);
    function Symbol(const Name:string):Pointer;
    function ScreenPermission(Request:Boolean):Boolean;
    function InputPermission(Request:Boolean):Boolean;
    function Displays:TMacCaptureDisplays;
    function ReadCursor(Display:Cardinal;out State:TRemoteCursorState):Boolean;
  end;
  TMacScreenCapture=class(TInterfacedObject,IScreenCapture)
  private
    FNative:TMacCaptureAccess;
    FHandle:Pointer;
    FDisplay,FFps:Cardinal;
    FShowsCursor:Boolean;
  public
    constructor Create(ANative:TMacCaptureAccess;Display,Fps:Cardinal;ShowsCursor:Boolean=True);
    destructor Destroy;override;
    function BackendName:string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out Frame:TCaptureFrame):Boolean;
    function IsActive:Boolean;
  end;
  TMacRemoteInputInjector=class(TInterfacedObject,IRemoteInputInjector)
  private
    FNative:TMacCaptureAccess;
    FHandle:Pointer;
    FEnabled:Boolean;
  public
    constructor Create(ANative:TMacCaptureAccess;Display:Cardinal);
    destructor Destroy;override;
    procedure SetEnabled(Value:Boolean);
    function IsEnabled:Boolean;
    procedure Inject(const Event:TRemoteInputEvent);
  end;
implementation
uses Math;
type
  TPermission=function(Request:LongInt):LongInt;cdecl;
  TDisplay=function(Index:Cardinal;out W,H:Cardinal):Cardinal;cdecl;
  TOpen=function(Display,Fps:Cardinal;ShowsCursor:LongInt;out Handle:Pointer;Error:PChar;Capacity:Cardinal):LongInt;cdecl;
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
function TMacCaptureAccess.Displays:TMacCaptureDisplays;
var D:TMacCaptureDisplay;I:Cardinal;
begin
  Result:=nil;
  for I:=0 to 31 do begin
    D.ID:=TDisplay(Symbol('la_capture_display'))(I,D.Width,D.Height);
    if D.ID=0 then Break;
    SetLength(Result,Length(Result)+1);Result[High(Result)]:=D;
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
constructor TMacScreenCapture.Create(ANative:TMacCaptureAccess;Display,Fps:Cardinal;ShowsCursor:Boolean);
begin inherited Create;FNative:=ANative;FDisplay:=Display;FFps:=Fps;FShowsCursor:=ShowsCursor;end;
destructor TMacScreenCapture.Destroy;
begin Stop;inherited Destroy;end;
function TMacScreenCapture.BackendName:string;
begin Result:='ScreenCaptureKit';end;
procedure TMacScreenCapture.Start;
var Error:array[0..511] of Char;Mask:TFPUExceptionMask;
begin
  if FHandle<>nil then Exit;
  FillChar(Error,SizeOf(Error),0);Mask:=GetExceptionMask;
  SetExceptionMask([exInvalidOp,exDenormalized,exZeroDivide,exOverflow,exUnderflow,exPrecision]);
  try
    if TOpen(FNative.Symbol('la_capture_open'))(FDisplay,FFps,Ord(FShowsCursor),FHandle,@Error[0],SizeOf(Error))<>0 then
      raise Exception.Create(string(PChar(@Error[0])));
  finally SetExceptionMask(Mask);end;
end;
procedure TMacScreenCapture.Stop;
begin if FHandle<>nil then begin TClose(FNative.Symbol('la_capture_close'))(FHandle);FHandle:=nil;end;end;
function TMacScreenCapture.IsActive:Boolean;
begin Result:=FHandle<>nil;end;
function TMacScreenCapture.CaptureFrame(out Frame:TCaptureFrame):Boolean;
var Status:LongInt;Error:array[0..511] of Char;CopyFrame:TCopy;Bytes:QWord;
begin
  Frame:=Default(TCaptureFrame);Result:=False;
  if FHandle=nil then Exit;
  FillChar(Error,SizeOf(Error),0);CopyFrame:=TCopy(FNative.Symbol('la_capture_copy'));
  Status:=CopyFrame(FHandle,nil,0,Frame.Width,Frame.Height,Frame.Stride,@Error[0],SizeOf(Error));
  if Status=1 then Exit;
  if Status<0 then raise Exception.Create(string(PChar(@Error[0])));
  Bytes:=QWord(Frame.Stride)*Frame.Height;
  if (Bytes=0) or (Bytes>256*1024*1024) then raise Exception.Create('Invalid captured frame dimensions');
  SetLength(Frame.Pixels,Bytes);
  Status:=CopyFrame(FHandle,@Frame.Pixels[0],Bytes,Frame.Width,Frame.Height,Frame.Stride,@Error[0],SizeOf(Error));
  if Status<0 then raise Exception.Create(string(PChar(@Error[0])));
  if Status<>0 then begin ClearCaptureFrame(Frame);Exit;end;
  Frame.PixelFormat:=cpfBgra32;Frame.TimestampMilliseconds:=GetTickCount64;Result:=True;
end;
constructor TMacRemoteInputInjector.Create(ANative:TMacCaptureAccess;Display:Cardinal);
begin
  inherited Create;FNative:=ANative;FHandle:=TInputOpen(FNative.Symbol('la_input_open'))(Display);
  if FHandle=nil then raise EOutOfMemory.Create('Could not create macOS input injector');
end;
destructor TMacRemoteInputInjector.Destroy;
begin if FHandle<>nil then TClose(FNative.Symbol('la_input_close'))(FHandle);inherited Destroy;end;
procedure TMacRemoteInputInjector.SetEnabled(Value:Boolean);
begin
  if Value and not FNative.InputPermission(False) then
    raise Exception.Create('Accessibility permission is required in macOS System Settings');
  TEnable(FNative.Symbol('la_input_enable'))(FHandle,Ord(Value));FEnabled:=Value;
end;
function TMacRemoteInputInjector.IsEnabled:Boolean;
begin Result:=FEnabled;end;
procedure TMacRemoteInputInjector.Inject(const Event:TRemoteInputEvent);
begin
  if not FEnabled then Exit;
  if TInject(FNative.Symbol('la_input_inject'))(FHandle,Ord(Event.Kind),Ord(Event.Action),Ord(Event.Button),
    Event.NormalizedX,Event.NormalizedY,Event.WheelDelta,Event.HidUsagePage,Event.HidUsageId,Event.CodePoint)<0 then begin
    FEnabled:=False;raise Exception.Create('macOS input permission was revoked');
  end;
end;
end.
