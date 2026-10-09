unit MacDisplayModes;
{$mode objfpc}{$H+}{$interfaces com}{$modeswitch objectivec1}
interface
uses LetsAssistDisplayModes;
function CreateMacDisplayModeControl(Display: Cardinal): IDisplayModeControl;
implementation
uses SysUtils, Math, MacOSAll, CocoaAll, LetsAssistCaptureIntf;
type
  TMacDisplayModeControl = class(TInterfacedObject, IDisplayModeControl, IDisplayLayoutControl)
  private
    FDisplay: CGDirectDisplayID;
    FOriginal: CGDisplayModeRef;
    FLastApplied: Cardinal;
    function CurrentMode: CGDisplayModeRef;
  public
    constructor Create(Display: Cardinal);
    destructor Destroy; override;
    function Modes(out Current: Cardinal): TDisplayModes;
    procedure Apply(NativeId: Cardinal);
    procedure Restore;
    function CaptureRegion: TCaptureRegion;
    function DesktopLayout: TDesktopLayout;
  end;
constructor TMacDisplayModeControl.Create(Display: Cardinal);
begin inherited Create;FDisplay:=Display;end;
destructor TMacDisplayModeControl.Destroy;
begin
  try Restore;except end;
  if FOriginal<>nil then CGDisplayModeRelease(FOriginal);
  inherited Destroy;
end;
function TMacDisplayModeControl.CurrentMode: CGDisplayModeRef;
begin
  if CGDisplayIsActive(FDisplay)=0 then raise Exception.Create('Capture display is no longer active');
  Result:=CGDisplayCopyDisplayMode(FDisplay);
  if Result=nil then raise Exception.Create('Cannot read the current display mode');
end;
function TMacDisplayModeControl.Modes(out Current: Cardinal): TDisplayModes;
var All,Desktop:CFArrayRef;NowMode,M:CGDisplayModeRef;D:TDisplayMode;I:CFIndex;
  Rotated:Boolean;Flags:UInt32;NativeWidth,NativeHeight:SizeUInt;
  Options:CFDictionaryRef;Key,Value:Pointer;
  procedure Add(M:CGDisplayModeRef);
  var W:Cardinal;J:CFIndex;Candidate:CGDisplayModeRef;Visible:Boolean;
  begin
    if CGDisplayModeIsUsableForDesktopGUI(M)=0 then Exit;
    Visible:=M=NowMode;
    if Desktop<>nil then for J:=0 to CFArrayGetCount(Desktop)-1 do begin
      Candidate:=CGDisplayModeRef(CFArrayGetValueAtIndex(Desktop,J));
      if (CGDisplayModeIsUsableForDesktopGUI(Candidate)<>0) and
        (CGDisplayModeGetWidth(Candidate)=CGDisplayModeGetWidth(M)) and
        (CGDisplayModeGetHeight(Candidate)=CGDisplayModeGetHeight(M)) then begin
        Visible:=True;Break;
      end;
    end;
    if not Visible then Exit;
    if (M<>NowMode) and (NativeWidth>0) and (NativeHeight>0) and
      ((CGDisplayModeGetWidth(M)>NativeWidth) or
       (CGDisplayModeGetHeight(M)>NativeHeight)) then Exit;
    Flags:=CGDisplayModeGetIOFlags(M);
    { Public IOKit flags: never-show and not-graphics-quality modes are driver
      implementation modes, not desktop choices. Preserve the actual current. }
    if (M<>NowMode) and ((Flags and ($80 or $1000))<>0) then Exit;
    D:=Default(TDisplayMode);D.NativeId:=Cardinal(CGDisplayModeGetIODisplayModeID(M));
    D.Width:=CGDisplayModeGetWidth(M);D.Height:=CGDisplayModeGetHeight(M);
    D.PixelWidth:=CGDisplayModeGetPixelWidth(M);D.PixelHeight:=CGDisplayModeGetPixelHeight(M);
    D.RefreshRate:=CGDisplayModeGetRefreshRate(M);
    if Rotated then begin
      W:=D.Width;D.Width:=D.Height;D.Height:=W;
      W:=D.PixelWidth;D.PixelWidth:=D.PixelHeight;D.PixelHeight:=W;
    end;
    AddDisplayMode(Result,D,Current);
  end;
begin
  Result:=nil;NowMode:=CurrentMode;
  try
    Current:=Cardinal(CGDisplayModeGetIODisplayModeID(NowMode));
    Rotated:=(Round(CGDisplayRotation(FDisplay)) mod 180)<>0;
    Desktop:=CGDisplayCopyAllDisplayModes(FDisplay,nil);
    NativeWidth:=0;NativeHeight:=0;
    try
      if Desktop<>nil then for I:=0 to CFArrayGetCount(Desktop)-1 do begin
        M:=CGDisplayModeRef(CFArrayGetValueAtIndex(Desktop,I));
        if ((CGDisplayModeGetIOFlags(M) and $02000000)<>0) and
          (CGDisplayModeGetWidth(M)=CGDisplayModeGetPixelWidth(M)) and
          (CGDisplayModeGetHeight(M)=CGDisplayModeGetPixelHeight(M)) and
          (CGDisplayModeGetWidth(M)*CGDisplayModeGetHeight(M)>NativeWidth*NativeHeight) then begin
          NativeWidth:=CGDisplayModeGetWidth(M);NativeHeight:=CGDisplayModeGetHeight(M);
        end;
      end;
      Key:=kCGDisplayShowDuplicateLowResolutionModes;Value:=kCFBooleanTrue;
      Options:=CFDictionaryCreate(nil,@Key,@Value,1,@kCFTypeDictionaryKeyCallBacks,@kCFTypeDictionaryValueCallBacks);
      try All:=CGDisplayCopyAllDisplayModes(FDisplay,Options);
      finally CFRelease(Options);end;
      Add(NowMode); { Preserve the current choice even for large catalogs. }
      if All=nil then Exit;
      try
        for I:=0 to CFArrayGetCount(All)-1 do Add(CGDisplayModeRef(CFArrayGetValueAtIndex(All,I)));
      finally CFRelease(All);end;
    finally if Desktop<>nil then CFRelease(Desktop);end;
  finally CGDisplayModeRelease(NowMode);end;
end;
procedure TMacDisplayModeControl.Apply(NativeId: Cardinal);
var All:CFArrayRef;NowMode,Chosen,M:CGDisplayModeRef;I:CFIndex;Code:CGError;
  Key,Value:Pointer;Options:CFDictionaryRef;
begin
  NowMode:=CurrentMode;Chosen:=nil;
  try
    Key:=kCGDisplayShowDuplicateLowResolutionModes;Value:=kCFBooleanTrue;
    Options:=CFDictionaryCreate(nil,@Key,@Value,1,@kCFTypeDictionaryKeyCallBacks,@kCFTypeDictionaryValueCallBacks);
    try All:=CGDisplayCopyAllDisplayModes(FDisplay,Options);
    finally CFRelease(Options);end;
    if All=nil then raise Exception.Create('No display modes available');
    try
      for I:=0 to CFArrayGetCount(All)-1 do begin
        M:=CGDisplayModeRef(CFArrayGetValueAtIndex(All,I));
        if (Cardinal(CGDisplayModeGetIODisplayModeID(M))=NativeId) and
          (CGDisplayModeIsUsableForDesktopGUI(M)<>0) then begin Chosen:=M;Break;end;
      end;
      if Chosen=nil then raise Exception.Create('Requested mode is no longer supported');
      Code:=CGDisplaySetDisplayMode(FDisplay,Chosen,nil);
      if Code<>kCGErrorSuccess then raise Exception.CreateFmt('Display mode change failed (%d)',[Code]);
      if FOriginal=nil then begin FOriginal:=NowMode;NowMode:=nil;end;
      FLastApplied:=NativeId;
    finally CFRelease(All);end;
  finally if NowMode<>nil then CGDisplayModeRelease(NowMode);end;
end;
procedure TMacDisplayModeControl.Restore;
var M:CGDisplayModeRef;Code:CGError;
begin
  if FOriginal=nil then Exit;
  if CGDisplayIsActive(FDisplay)=0 then raise Exception.Create('Cannot restore a detached display');
  M:=CurrentMode;
  try
    { Do not overwrite a resolution the local user subsequently selected. }
    if Cardinal(CGDisplayModeGetIODisplayModeID(M))=FLastApplied then begin
      Code:=CGDisplaySetDisplayMode(FDisplay,FOriginal,nil);
      if Code<>kCGErrorSuccess then raise Exception.CreateFmt('Display restore failed (%d)',[Code]);
    end;
    CGDisplayModeRelease(FOriginal);FOriginal:=nil;
  finally CGDisplayModeRelease(M);end;
end;
function TMacDisplayModeControl.CaptureRegion: TCaptureRegion;
var Bounds:CGRect;M:CGDisplayModeRef;W,H,T:Cardinal;
begin
  M:=CurrentMode;
  try
    Bounds:=CGDisplayBounds(FDisplay);W:=CGDisplayModeGetPixelWidth(M);H:=CGDisplayModeGetPixelHeight(M);
    if (Round(CGDisplayRotation(FDisplay)) mod 180)<>0 then begin T:=W;W:=H;H:=T;end;
    Result:=CreateCaptureRegion(Round(Bounds.origin.x),Round(Bounds.origin.y),W,H);
  finally CGDisplayModeRelease(M);end;
end;
function TMacDisplayModeControl.DesktopLayout: TDesktopLayout;
var Screens:NSArray;Screen:NSScreen;Number:NSNumber;I:NSUInteger;
  Frame,Work:NSRect;LogicalBounds:CGRect;Top,WorkInset:Double;Height,Inset:Integer;
begin
  Result:=Default(TDesktopLayout);
  Screens:=NSScreen.screens;
  if (Screens=nil) or (Screens.count=0) then Exit;
  for I:=0 to Screens.count-1 do begin
    Screen:=NSScreen(Screens.objectAtIndex(I));
    Number:=NSNumber(Screen.deviceDescription.objectForKey(NSSTR('NSScreenNumber')));
    if (Number=nil) or (Number.unsignedIntValue<>FDisplay) then Continue;
    Frame:=Screen.frame;Work:=Screen.visibleFrame;
    { AppKit reports points, including scaled/Retina and rotated displays.
      visibleFrame also reserves a notch; never interpret its Dock/bottom inset
      as menu height. Keep menu space when the user's menu bar auto-hides. }
    Top:=NSStatusBar.systemStatusBar.thickness;
    WorkInset:=Frame.origin.y+Frame.size.height-Work.origin.y-Work.size.height;
    if WorkInset>Top then Top:=WorkInset;
    { Quartz reflects a just-applied mode immediately; AppKit can still cache
      the previous frame until its screen-change notification is processed. }
    LogicalBounds:=CGDisplayBounds(FDisplay);
    Height:=Round(LogicalBounds.size.height);
    if Height<1 then Height:=Round(Frame.size.height);
    if Height<1 then Height:=1;
    Inset:=Math.Ceil(Top);if Inset<0 then Inset:=0;
    if Inset>Height div 4 then Inset:=Height div 4;
    Result.Height:=Height;Result.TopInset:=Inset;
    Exit;
  end;
end;
function CreateMacDisplayModeControl(Display: Cardinal): IDisplayModeControl;
begin Result:=TMacDisplayModeControl.Create(Display);end;
end.
