unit LinuxScreenCapture;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses SysUtils,Dynlibs,LetsAssistCaptureIntf,LetsAssistRemoteInputIntf,LetsAssistCursorProtocol;
type
  { The session controller requests OS authorization after authentication and
    starts its ordinary capture worker only once State reports a live stream. }
  TLinuxDesktopAccess=class
  private
    FLibrary:TLibHandle;
    FHandle:Pointer;
    FOpen:function(Parent:PChar;FPS,Features:Cardinal):Pointer;cdecl;
    FOpenMonitor:function(Parent:PChar;FPS,Features:Cardinal;Left,Top:LongInt;Width,Height:Cardinal):Pointer;cdecl;
    FTarget:TCaptureRegion;FTargetConfigured:Boolean;
    FClose:procedure(Handle:Pointer);cdecl;
    FState:function(Handle:Pointer;Error:PChar;Capacity:Cardinal):LongInt;cdecl;
    FFrame:function(Handle,Pixels:Pointer;Capacity:QWord;out Width,Height:Cardinal;out Timestamp:QWord):Int64;cdecl;
    FNotify:function(Handle:Pointer;Callback:TCaptureFrameReady;Context:Pointer):LongInt;cdecl;
    FInputCapabilities:function(Handle:Pointer):Cardinal;cdecl;
    FControl:function(Handle:Pointer;Enabled:LongInt):LongInt;cdecl;
    FControlEnabled:function(Handle:Pointer):LongInt;cdecl;
    FMainWindowControl:function(Handle:Pointer):LongInt;cdecl;
    FBannerRect:function(Handle:Pointer;Left,Top:LongInt;Width,Height:Cardinal):LongInt;cdecl;
    FGeometry:function(Handle:Pointer;out Left,Top:LongInt;out Width,Height:Cardinal):LongInt;cdecl;
    FUpdateGeometry:function(Handle:Pointer;Left,Top:LongInt;Width,Height,PixelWidth,PixelHeight:Cardinal):LongInt;cdecl;
    FClipboardSequence:function(Handle:Pointer):QWord;cdecl;
    FClipboardRead:function(Handle:Pointer;Text:Pointer;Capacity:Cardinal;out Length:Cardinal;out Revision:QWord):LongInt;cdecl;
    FClipboardWrite:function(Handle:Pointer;Text:Pointer;Length:Cardinal;out Revision:QWord):LongInt;cdecl;
    FCursor:function(Handle,Values,Pixels:Pointer;Capacity:Cardinal):LongInt;cdecl;
    FInject:function(Handle:Pointer;Kind,Action,Button,X,Y:Cardinal;Wheel:LongInt;
      Page,Usage,CodePoint:Cardinal):LongInt;cdecl;
    function Symbol(const Name:string):Pointer;
  public
    constructor Create(const LibraryPath:string);
    destructor Destroy;override;
    procedure BeginSession(const ParentWindow:string;FPS:Cardinal;RequestClipboard:Boolean=False;SeparateCursor:Boolean=False);
    procedure EndSession;
    procedure SetTargetMonitor(const Region:TCaptureRegion);
    function State(out Detail:string):Integer;
    function ReadFrame(out Frame:TCaptureFrame):Boolean;
    function SetNotification(Callback:TCaptureFrameReady;Context:Pointer):Boolean;
    function InputCapabilities:Cardinal;
    { Configure the actual banner bounds in stream logical coordinates while
      remote input is disabled. Input fails closed until bounds are supplied. }
    procedure UseMainWindowControl;
    procedure SetBannerProtection(Left,Top:LongInt;Width,Height:Cardinal);
    procedure GetLogicalGeometry(out Left,Top:LongInt;out Width,Height:Cardinal);
    procedure UpdateDisplayGeometry(const Logical,Physical:TCaptureRegion);
    procedure SetInputEnabled(Value:Boolean);
    function InputEnabled:Boolean;
    { True means queued; False means intentionally filtered by banner policy. }
    function InjectInput(const Event:TRemoteInputEvent):Boolean;
    function ClipboardSequence:QWord;
    function ReadClipboard(out Text:UTF8String;out Revision:QWord):Boolean;
    function WriteClipboard(const Text:UTF8String):QWord;
    function ReadCursor(out CursorState:TRemoteCursorState):Boolean;
  end;
  TLinuxRemoteInputInjector=class(TInterfacedObject,IRemoteInputInjector)
  private FAccess:TLinuxDesktopAccess;
  public
    constructor Create(Access:TLinuxDesktopAccess);
    destructor Destroy;override;
    procedure SetEnabled(Value:Boolean);
    function IsEnabled:Boolean;
    procedure Inject(const Event:TRemoteInputEvent);
  end;
  TLinuxScreenCapture=class(TInterfacedObject,IScreenCapture,ICaptureFrameNotification)
  private
    FAccess:TLinuxDesktopAccess;
    FActive:Boolean;
  public
    constructor Create(Access:TLinuxDesktopAccess);
    destructor Destroy;override;
    function BackendName:string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out Frame:TCaptureFrame):Boolean;
    function IsActive:Boolean;
    function SetFrameNotification(Callback:TCaptureFrameReady;Context:Pointer):Boolean;
  end;
implementation
uses LetsAssistCaptureActivity,LetsAssistProtocol,LinuxDesktopEnvironment;
function TLinuxDesktopAccess.Symbol(const Name:string):Pointer;
begin
  Result:=GetProcedureAddress(FLibrary,Name);
  if Result=nil then raise Exception.Create('Missing Linux desktop ABI symbol: '+Name);
end;
constructor TLinuxDesktopAccess.Create(const LibraryPath:string);
var ABI:function:Cardinal;cdecl;
begin
  inherited Create;FLibrary:=LoadLibrary(LibraryPath);
  if FLibrary=NilHandle then raise Exception.Create('Cannot load Linux desktop runtime: '+GetLoadErrorStr);
  Pointer(ABI):=Symbol('la_wayland_abi');
  if ABI()<>1 then raise Exception.Create('Unsupported Linux desktop ABI');
  Pointer(FOpenMonitor):=Symbol('la_wayland_open_monitor');
  Pointer(FOpen):=Symbol('la_wayland_open_features');Pointer(FClose):=Symbol('la_wayland_close');
  Pointer(FState):=Symbol('la_wayland_state');Pointer(FFrame):=Symbol('la_wayland_frame');
  Pointer(FNotify):=Symbol('la_wayland_notify');
  Pointer(FInputCapabilities):=Symbol('la_wayland_input_capabilities');
  Pointer(FControl):=Symbol('la_wayland_control');Pointer(FControlEnabled):=Symbol('la_wayland_control_enabled');
  Pointer(FBannerRect):=Symbol('la_wayland_banner_rect');
  Pointer(FMainWindowControl):=Symbol('la_wayland_main_window_control');
  Pointer(FGeometry):=Symbol('la_wayland_geometry');
  Pointer(FUpdateGeometry):=Symbol('la_wayland_update_geometry');
  Pointer(FClipboardSequence):=Symbol('la_wayland_clipboard_sequence');
  Pointer(FClipboardRead):=Symbol('la_wayland_clipboard_read');
  Pointer(FClipboardWrite):=Symbol('la_wayland_clipboard_write');
  Pointer(FCursor):=Symbol('la_wayland_cursor');
  Pointer(FInject):=Symbol('la_wayland_inject');
end;
destructor TLinuxDesktopAccess.Destroy;
begin EndSession;if FLibrary<>NilHandle then UnloadLibrary(FLibrary);inherited Destroy;end;
procedure TLinuxDesktopAccess.BeginSession(const ParentWindow:string;FPS:Cardinal;RequestClipboard,SeparateCursor:Boolean);
var Features:Cardinal;
begin
  Features:=Ord(RequestClipboard) or (Ord(SeparateCursor) shl 1) or (Ord(LinuxIsGnome) shl 2);
  if FHandle<>nil then raise Exception.Create('A Linux desktop session is already open');
  if FTargetConfigured then FHandle:=FOpenMonitor(PChar(ParentWindow),FPS,
    Features,FTarget.Left,FTarget.Top,FTarget.Width,FTarget.Height)
  else FHandle:=FOpen(PChar(ParentWindow),FPS,Features);
  if FHandle=nil then raise Exception.Create('Cannot request Linux desktop authorization');
end;
procedure TLinuxDesktopAccess.SetTargetMonitor(const Region:TCaptureRegion);
begin
  if FHandle<>nil then raise Exception.Create('Cannot select a monitor during an authorized desktop session');
  if (Region.Width=0) or (Region.Height=0) then raise Exception.Create('Invalid capture monitor geometry');
  FTarget:=Region;FTargetConfigured:=True;
end;
procedure TLinuxDesktopAccess.EndSession;
var Handle:Pointer;
begin
  Handle:=FHandle;FHandle:=nil;
  if Handle<>nil then begin FNotify(Handle,nil,nil);FClose(Handle);end;
end;
function TLinuxDesktopAccess.ClipboardSequence:QWord;
begin Result:=0;if FHandle<>nil then Result:=FClipboardSequence(FHandle);end;
function TLinuxDesktopAccess.ReadClipboard(out Text:UTF8String;out Revision:QWord):Boolean;
var Length_:Cardinal;Status:LongInt;
begin
  Text:='';Revision:=0;Result:=False;if FHandle=nil then Exit;
  SetLength(Text,LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE);
  Status:=FClipboardRead(FHandle,@Text[1],Length(Text),Length_,Revision);
  if (Status=1) and (Length_<=Cardinal(Length(Text))) then begin SetLength(Text,Length_);Exit(True);end;
  FillChar(Text[1],Length(Text),0);Text:='';
  if Status<0 then raise Exception.Create('Wayland clipboard access is unavailable');
end;
function TLinuxDesktopAccess.WriteClipboard(const Text:UTF8String):QWord;
begin
  if (FHandle=nil) or (FClipboardWrite(FHandle,PChar(Text),Length(Text),Result)<>0) then
    raise Exception.Create('Cannot write the Wayland clipboard');
end;
function TLinuxDesktopAccess.ReadCursor(out CursorState:TRemoteCursorState):Boolean;
var V:array[0..10]of Cardinal;Status:LongInt;
begin
  CursorState:=Default(TRemoteCursorState);Result:=False;if FHandle=nil then Exit;
  SetLength(CursorState.ImagePixels,REMOTE_CURSOR_MAX_IMAGE_DIMENSION*REMOTE_CURSOR_MAX_IMAGE_DIMENSION*4);
  FillChar(V,SizeOf(V),0);Status:=FCursor(FHandle,@V[0],@CursorState.ImagePixels[0],Length(CursorState.ImagePixels));
  if Status<>1 then begin CursorState.ImagePixels:=nil;Exit;end;
  CursorState.Visible:=V[0]<>0;CursorState.NormalizedX:=V[1];CursorState.NormalizedY:=V[2];
  CursorState.Shape:=rcsArrow;CursorState.Width:=V[3];CursorState.Height:=V[4];
  if CursorState.Width=0 then CursorState.Width:=1;if CursorState.Height=0 then CursorState.Height:=1;
  CursorState.HotspotX:=V[5];CursorState.HotspotY:=V[6];
  if (V[7]>REMOTE_CURSOR_MAX_IMAGE_DIMENSION) or (V[8]>REMOTE_CURSOR_MAX_IMAGE_DIMENSION) then
    raise Exception.Create('Invalid Linux cursor dimensions');
  CursorState.ImageWidth:=V[7];CursorState.ImageHeight:=V[8];CursorState.ImageHotspotX:=V[9];CursorState.ImageHotspotY:=V[10];
  SetLength(CursorState.ImagePixels,CursorState.ImageWidth*CursorState.ImageHeight*4);
  if Length(CursorState.ImagePixels)>0 then CursorState.ImageID:=CursorImageFingerprint(CursorState);
  Result:=True;
end;
function TLinuxDesktopAccess.State(out Detail:string):Integer;
var Error:array[0..255] of Char;
begin
  Detail:='';if FHandle=nil then Exit(-2);
  FillChar(Error,SizeOf(Error),0);Result:=FState(FHandle,@Error[0],SizeOf(Error));
  Detail:=StrPas(@Error[0]);
end;
function TLinuxDesktopAccess.SetNotification(Callback:TCaptureFrameReady;Context:Pointer):Boolean;
begin Result:=(FHandle<>nil) and (FNotify(FHandle,Callback,Context)=0);end;
function TLinuxDesktopAccess.InputCapabilities:Cardinal;
begin Result:=0;if FHandle<>nil then Result:=FInputCapabilities(FHandle);end;
function TLinuxDesktopAccess.InputEnabled:Boolean;
begin Result:=(FHandle<>nil) and (FControlEnabled(FHandle)<>0);end;
procedure TLinuxDesktopAccess.UseMainWindowControl;
begin
  if (FHandle=nil) or (FMainWindowControl(FHandle)<>0) then
    raise Exception.Create('Cannot enable main-window session control');
end;
procedure TLinuxDesktopAccess.SetBannerProtection(Left,Top:LongInt;Width,Height:Cardinal);
begin
  if FHandle=nil then raise Exception.Create('Linux remote desktop is not authorized');
  if FBannerRect(FHandle,Left,Top,Width,Height)<>0 then
    raise Exception.Create('Cannot protect the Linux session banner bounds');
end;
procedure TLinuxDesktopAccess.GetLogicalGeometry(out Left,Top:LongInt;out Width,Height:Cardinal);
begin
  if (FHandle=nil) or (FGeometry(FHandle,Left,Top,Width,Height)<>0) then
    raise Exception.Create('The portal did not provide the selected monitor logical geometry');
end;
procedure TLinuxDesktopAccess.UpdateDisplayGeometry(const Logical,Physical:TCaptureRegion);
var Status:LongInt;Detail:string;
begin
  if FHandle=nil then raise Exception.Create('Cannot update geometry after the desktop session closed');
  Status:=FUpdateGeometry(FHandle,Logical.Left,Logical.Top,
      Logical.Width,Logical.Height,Physical.Width,Physical.Height);
  if Status<>0 then begin
    State(Detail);
    raise Exception.CreateFmt('Cannot update Wayland geometry (%d): logical %dx%d, pixels %dx%d; %s',
      [Status,Logical.Width,Logical.Height,Physical.Width,Physical.Height,Detail]);
  end;
end;
procedure TLinuxDesktopAccess.SetInputEnabled(Value:Boolean);
var Status:LongInt;Detail:string;
begin
  if (FHandle=nil) and not Value then Exit;
  if FHandle=nil then raise Exception.Create('Linux remote desktop is not authorized');
  if Value and (InputCapabilities<>31) then raise Exception.Create('Linux desktop does not offer all required input capabilities');
  Status:=FControl(FHandle,Ord(Value));
  if Status<>0 then begin
    State(Detail);
    raise Exception.CreateFmt('Linux remote input control is unavailable (%d): %s',[Status,Detail]);
  end;
end;
function TLinuxDesktopAccess.InjectInput(const Event:TRemoteInputEvent):Boolean;
var Status:LongInt;
begin
  if FHandle=nil then raise Exception.Create('Linux remote input is disabled');
  Status:=FInject(FHandle,Ord(Event.Kind),Ord(Event.Action),Ord(Event.Button),
    Event.NormalizedX,Event.NormalizedY,Event.WheelDelta,Event.HidUsagePage,Event.HidUsageId,Event.CodePoint);
  if Status<0 then begin
    SetInputEnabled(False);
    raise Exception.CreateFmt('Linux remote input was refused (%d)',[Status]);
  end;
  Result:=Status=0;
end;
function TLinuxDesktopAccess.ReadFrame(out Frame:TCaptureFrame):Boolean;
var Size,Copied:Int64;Attempt:Integer;Detail:string;
begin
  Frame:=Default(TCaptureFrame);Result:=False;
  if State(Detail)<0 then raise Exception.Create('Linux desktop capture ended: '+Detail);
  for Attempt:=1 to 2 do begin
    Size:=FFrame(FHandle,nil,0,Frame.Width,Frame.Height,Frame.TimestampMilliseconds);
    if Size=0 then Exit;
    if (Size<0) or (Size>134217728) or (Size<>Int64(Frame.Width)*Frame.Height*4) then
      raise Exception.Create('Invalid Linux capture frame');
    SetLength(Frame.Pixels,SizeInt(Size));
    Copied:=FFrame(FHandle,@Frame.Pixels[0],Size,Frame.Width,Frame.Height,Frame.TimestampMilliseconds);
    if Copied=Size then begin
      Frame.Stride:=Frame.Width*4;Frame.PixelFormat:=cpfBgra32;
      Frame.Activity.Kind:=cakUnavailable; { No invented damage metadata. }
      Exit(True);
    end;
    ClearCaptureFrame(Frame);
  end;
end;
constructor TLinuxScreenCapture.Create(Access:TLinuxDesktopAccess);
begin inherited Create;if Access=nil then raise Exception.Create('Linux desktop access is required');FAccess:=Access;end;
destructor TLinuxScreenCapture.Destroy;
begin Stop;inherited Destroy;end;
function TLinuxScreenCapture.BackendName:string;
begin Result:='Wayland ScreenCast portal / PipeWire BGRA';end;
procedure TLinuxScreenCapture.Start;
var Detail:string;
begin
  if FAccess.State(Detail)<>1 then raise Exception.Create('Linux desktop is not authorized and streaming: '+Detail);
  FActive:=True;
end;
procedure TLinuxScreenCapture.Stop;
begin FActive:=False;FAccess.SetNotification(nil,nil);end;
function TLinuxScreenCapture.CaptureFrame(out Frame:TCaptureFrame):Boolean;
begin Frame:=Default(TCaptureFrame);Result:=FActive and FAccess.ReadFrame(Frame);end;
function TLinuxScreenCapture.IsActive:Boolean;
begin Result:=FActive;end;
function TLinuxScreenCapture.SetFrameNotification(Callback:TCaptureFrameReady;Context:Pointer):Boolean;
begin Result:=FAccess.SetNotification(Callback,Context);end;
constructor TLinuxRemoteInputInjector.Create(Access:TLinuxDesktopAccess);
begin inherited Create;if Access=nil then raise Exception.Create('Linux desktop access is required');FAccess:=Access;end;
destructor TLinuxRemoteInputInjector.Destroy;
begin try SetEnabled(False);except end;inherited Destroy;end;
procedure TLinuxRemoteInputInjector.SetEnabled(Value:Boolean);
begin FAccess.SetInputEnabled(Value);end;
function TLinuxRemoteInputInjector.IsEnabled:Boolean;
begin Result:=FAccess.InputEnabled;end;
procedure TLinuxRemoteInputInjector.Inject(const Event:TRemoteInputEvent);
begin
  { The shared resolution transaction suspends the injector while session
    permission remains granted. Match the Windows/macOS adapters: discard
    queued events during that suspension instead of failing authentication. }
  if not FAccess.InputEnabled then Exit;
  FAccess.InjectInput(Event);
end;
end.
