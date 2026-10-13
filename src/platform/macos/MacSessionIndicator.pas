unit MacSessionIndicator;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistSessionIndicator, MacScreenCapture;
type
  EMacSessionIndicatorInput=class(Exception);
  TMacSessionIndicator=class(TSessionIndicator)
  private
    FNative:TMacCaptureAccess;
    FHandle:Pointer;
    FDisplay:Cardinal;
    function GetWindowId:Cardinal;
    function GetVisible:Boolean;
  public
    constructor Create(Native:TMacCaptureAccess);
    destructor Destroy;override;
    procedure Show(ControlActive:Boolean);override;
    procedure Hide;override;
    procedure SetTargetDisplay(Display:Cardinal);
    property WindowId:Cardinal read GetWindowId;
    property Visible:Boolean read GetVisible;
  end;
implementation
uses LetsAssistStrings;
type
  TOpen=function(PaddingX,PaddingY,Margin,Alpha:Cardinal):Pointer;cdecl;
  TWindow=function(Handle:Pointer):Cardinal;cdecl;
  TVisible=function(Handle:Pointer):LongInt;cdecl;
  TShow=function(Handle:Pointer;Text:PChar):LongInt;cdecl;
  TClick=procedure(Context:Pointer);cdecl;
  TSetClick=procedure(Handle:Pointer;Callback:TClick;Context:Pointer;Enabled:LongInt);cdecl;
  TAction=procedure(Handle:Pointer);cdecl;
  TBorder=procedure(Handle:Pointer;Display:Cardinal;Suspended:LongInt);cdecl;
procedure IndicatorClicked(Context:Pointer);cdecl;
begin
  { The native tap queues only a weak native owner + session generation.
    AppKit invokes Pascal on the UI thread after rechecking visibility. }
  TMacSessionIndicator(Context).RequestControlToggle;
end;
constructor TMacSessionIndicator.Create(Native:TMacCaptureAccess);
begin
  inherited Create;FNative:=Native;
  FHandle:=TOpen(FNative.Symbol('la_indicator_open'))(SESSION_INDICATOR_PADDING_X,
    SESSION_INDICATOR_PADDING_Y,SESSION_INDICATOR_TOP_MARGIN,SESSION_INDICATOR_ALPHA);
  if FHandle=nil then raise Exception.Create('Session indicator creation failed');
end;
destructor TMacSessionIndicator.Destroy;
begin
  if FHandle<>nil then TSetClick(FNative.Symbol('la_indicator_set_click'))(FHandle,nil,nil,0);
  if FHandle<>nil then TAction(FNative.Symbol('la_indicator_close'))(FHandle);
  inherited Destroy;
end;
function TMacSessionIndicator.GetWindowId:Cardinal;
begin
  Result:=TWindow(FNative.Symbol('la_indicator_window'))(FHandle);
  { Zero means no exclusion in the capture ABI; never silently pass it for an
    indicator whose native window was not actually created. }
  if (Result=0) or (Result>Cardinal(High(LongInt))) then
    raise Exception.Create('Session indicator creation failed');
end;
function TMacSessionIndicator.GetVisible:Boolean;
begin Result:=TVisible(FNative.Symbol('la_indicator_visible'))(FHandle)<>0;end;
procedure TMacSessionIndicator.Show(ControlActive:Boolean);
var Caption:UTF8String;Border:TBorder;Status:LongInt;
begin
  { Keep older helpers usable; rebuilding the native capture library enables
    the border and selected-display placement. }
  Pointer(Border):=FNative.OptionalSymbol('la_indicator_set_border');
  if Assigned(Border) then Border(FHandle,FDisplay,Ord(ControlSuspended));
  TSetClick(FNative.Symbol('la_indicator_set_click'))(FHandle,@IndicatorClicked,Self,Ord(ControlActive or ControlSuspended));
  if ControlActive then Caption:=StrRemoteControlActive
  else if ControlSuspended then Caption:=StrRemoteControlSuspended
  else Caption:=StrSessionActive;
  Status:=TShow(FNative.Symbol('la_indicator_show'))(FHandle,PChar(Caption));
  if Status=-2 then
    raise EMacSessionIndicatorInput.Create('Local banner input unavailable; check macOS Accessibility permission');
  if Status<>0 then
    raise Exception.Create('Session indicator layout is invalid');
end;
procedure TMacSessionIndicator.SetTargetDisplay(Display:Cardinal);
begin FDisplay:=Display;end;
procedure TMacSessionIndicator.Hide;
begin
  TSetClick(FNative.Symbol('la_indicator_set_click'))(FHandle,nil,nil,0);
  TAction(FNative.Symbol('la_indicator_hide'))(FHandle);
end;
end.
