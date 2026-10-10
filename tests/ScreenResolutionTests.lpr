program ScreenResolutionTests;
{$mode objfpc}{$H+}{$interfaces com}
uses SysUtils,LetsAssistCaptureIntf,LetsAssistDisplayModes,LetsAssistDisplayResolutionProtocol,
  LetsAssistSessionScreenResolution,LetsAssistLog
  {$ifdef windows},Types,WindowsDisplayModes{$endif};
type
  TBackend=class(TInterfacedObject,IDisplayModeControl,IDisplayLayoutControl)
    LayoutInfo:TDesktopLayout;
    List:TDisplayModes;Current,Applied,Restores:Cardinal;FailApply:Boolean;
    function DesktopLayout:TDesktopLayout;
    function Modes(out Value:Cardinal):TDisplayModes;
    procedure Apply(Value:Cardinal);
    procedure Restore;
    function CaptureRegion:TCaptureRegion;
  end;
  TPeer=class
    Last,LastLayout:UTF8String;Sent:Integer;SendOK:Boolean;Backend:TBackend;
    function Send(const Text:UTF8String):Boolean;
    procedure Apply(Value:Cardinal);
    procedure Log(Level:TLogLevel;const Text:string);
  end;
procedure Check(Value:Boolean;const Text:string);
begin if not Value then raise Exception.Create(Text);end;
function TBackend.DesktopLayout:TDesktopLayout;
begin Result:=LayoutInfo;end;
function TBackend.Modes(out Value:Cardinal):TDisplayModes;
begin Value:=Current;Result:=Copy(List);end;
procedure TBackend.Apply(Value:Cardinal);
begin if FailApply then raise Exception.Create('native mode failure');Inc(Applied);Current:=Value;end;
procedure TBackend.Restore;
begin Inc(Restores);Current:=10;end;
function TBackend.CaptureRegion:TCaptureRegion;
begin Result:=CreateCaptureRegion(0,0,1280,720);end;
function TPeer.Send(const Text:UTF8String):Boolean;
begin Last:=Text;if Pos('layout|',Text)=1 then LastLayout:=Text;Inc(Sent);Result:=SendOK;end;
procedure TPeer.Apply(Value:Cardinal);
begin Backend.Apply(Value);end;
procedure TPeer.Log(Level:TLogLevel;const Text:string);
begin end;
var A,R:TPeer;Viewer,Receiver:TSessionScreenResolution;Hold:IDisplayModeControl;
 M:TResolutionMessage;Original,Request:UTF8String;I,Before:Integer;D:TDisplayMode;List:TDisplayModes;Order:TDisplayModeIndices;DefaultIndex:Integer;
begin
  {$ifdef windows}
  Check(WindowsDesktopLayout(Types.Rect(-1920,-100,0,980),Types.Rect(-1920,-100,0,932)).TopInset=0,
    'Bottom taskbar reserved a top band');
  Check(WindowsDesktopLayout(Types.Rect(-1920,-100,0,980),Types.Rect(-1872,-100,0,980)).TopInset=0,
    'Side taskbar reserved a top band');
  Check(WindowsDesktopLayout(Types.Rect(-1920,-100,0,980),Types.Rect(-1920,-52,0,980)).TopInset=48,
    'Top taskbar not relative to captured monitor');
  Check(WindowsDesktopLayout(Types.Rect(0,0,3840,2160),Types.Rect(0,96,3840,2160)).Height=2160,
    'Desktop layout lost captured 4K height');
  {$endif}
  A:=TPeer.Create;R:=TPeer.Create;A.SendOK:=True;R.SendOK:=True;
  R.Backend:=TBackend.Create;Hold:=R.Backend;R.Backend.Current:=10;
  SetLength(R.Backend.List,2);
  for I:=0 to 1 do begin
    D:=Default(TDisplayMode);D.NativeId:=10+I;D.Width:=1280+I*640;D.Height:=720+I*360;
    D.PixelWidth:=D.Width*2;D.PixelHeight:=D.Height*2;R.Backend.List[I]:=D;
  end;
  Viewer:=TSessionScreenResolution.Create(@A.Send,nil,@A.Log);
  Receiver:=TSessionScreenResolution.Create(@R.Send,@R.Apply,@R.Log);Receiver.SetBackend(Hold);
  try
    Check(not Viewer.RequestCatalog(False,0),'Unnegotiated catalog request');
    A.SendOK:=False;Check(not Viewer.RequestCatalog(True,0) and not Viewer.Pending,'Failed send became pending');
    A.SendOK:=True;Check(Viewer.RequestCatalog(True,100),'Request catalog');
    Request:=A.Last;Receiver.Receive(True,True,Request);Original:=R.Last;
    Check(DecodeResolutionMessage(Original,M) and (Length(M.Modes)=2) and (M.Selected=1),'Supported/current modes reply');
    Viewer.Receive(False,False,Original);Check(Viewer.Pending,'Unnegotiated reply admitted');
    M.Sequence:=M.Sequence+1;Viewer.Receive(True,False,EncodeResolutionMessage(M));Check(Viewer.Pending,'Wrong sequence admitted');
    Viewer.Receive(True,False,Original);Check(Viewer.HaveCatalog and not Viewer.Pending,'Catalog confirmation');
    Check(not Viewer.RequestMode(True,5,200),'Nonexistent mode requested');
    Check(Viewer.RequestMode(True,0,200),'Current mode confirmation request');
    Receiver.Receive(True,True,A.Last);Viewer.Receive(True,False,R.Last);
    Check(R.Backend.Applied=0,'Current mode unnecessarily restarted capture');
    Check(Viewer.RequestMode(True,1,200) and (Viewer.Selected=1),'Selection changed before acknowledgement');
    Receiver.Receive(False,True,A.Last);Check(R.Backend.Applied=0,'Unnegotiated mode applied');
    Receiver.Receive(True,True,A.Last);Check((R.Backend.Applied=1) and (R.Backend.Current=11),'Native mode not applied');
    Viewer.Receive(True,False,R.Last);Check((Viewer.Selected=2) and not Viewer.Pending,'Applied mode not confirmed');
    Check(Viewer.HaveDefaultMode and SameDisplayModeSize(Viewer.DefaultMode,R.Backend.List[0]),
      'Default changed with selection');
    Before:=R.Backend.Applied;
    Receiver.Receive(True,True,'set|90|9999|1');Check(R.Backend.Applied=Cardinal(Before),'Stale catalog applied');
    Sleep(260);
    Viewer.RequestCatalog(True,300);Receiver.Receive(True,True,A.Last);Viewer.Receive(True,False,R.Last);
    Check(Viewer.RequestMode(True,0,301),'Second supported mode request');
    SetLength(R.Backend.List,1);R.Backend.List[0].NativeId:=11;
    Receiver.Receive(True,True,A.Last);
    Check(Viewer.Receive(True,False,R.Last) and (Viewer.Selected=2),'Disappeared mode did not produce error');
    Check(R.Backend.Applied=Cardinal(Before),'Disappeared mode applied');
    Viewer.RequestCatalog(True,400);Viewer.Poll(10401);Check(not Viewer.Pending,'Catalog timeout');
    R.Backend.LayoutInfo.Height:=720;R.Backend.LayoutInfo.TopInset:=24;
    Viewer.RequestCatalog(True,500);Receiver.Receive(True,True,A.Last);
    Check(DecodeResolutionMessage(R.LastLayout,M) and (M.Command=rcLayout),
      'Native layout sidecar missing');
    Viewer.Receive(False,False,R.LastLayout);
    Check(Viewer.DesktopLayout.Height=0,'Unnegotiated layout accepted');
    Inc(M.Sequence);Viewer.Receive(True,False,EncodeResolutionMessage(M));
    Check(Viewer.DesktopLayout.Height=0,'Uncorrelated layout accepted');
    Viewer.Receive(True,False,R.LastLayout);
    Check(Viewer.DesktopLayout.Height=0,'Layout applied before catalog confirmation');
    Viewer.Receive(True,False,R.Last);
    Check((Viewer.DesktopLayout.Height=720) and (Viewer.DesktopLayout.TopInset=24),
      'Correlated assisted layout not committed');
    M.Command:=rcLayout;M.Layout.TopInset:=40;
    Viewer.Receive(True,False,EncodeResolutionMessage(M));
    Check(Viewer.DesktopLayout.TopInset=24,'Late layout changed committed geometry');
    R.Backend.LayoutInfo.Height:=1080;R.Backend.LayoutInfo.TopInset:=0;
    Viewer.RequestCatalog(True,550);Receiver.Receive(True,True,A.Last);
    Viewer.Receive(True,False,R.LastLayout);Viewer.Receive(True,False,R.Last);
    Check((Viewer.DesktopLayout.Height=1080) and (Viewer.DesktopLayout.TopInset=0),
      'Zero-inset Windows layout was treated as missing layout');
    Viewer.RequestCatalog(True,600);Request:=A.Last;Viewer.Reset;
    Check(Viewer.DesktopLayout.Height=0,'Layout leaked into next session');
    Viewer.Receive(True,False,Original);Check(not Viewer.HaveCatalog,'Stale reply after session reset');
    Check(not Viewer.HaveDefaultMode,'Default not reset with session');
    Receiver.Reset;Check(R.Backend.Restores=1,'Session resolution not restored');
    Check(not Assigned(Receiver.Backend),'Restore guard not released');
    for Original in ['layout|1|0|0','layout|1|720|181','layout|1|720|-1',
      'layout|1|32769|22','layout|1|720','layout|1|720|22|extra','','list|0','list|-1','list|1|extra','set|1|1|0','set|1|0|1',
      'catalog|1|1|2|1280,720,1280,720','catalog|1|1|1|0,720,1280,720',
      'catalog|1|1|1|1280,720,9999999999,720','catalog|1|1|1|1,2,3'] do
      Check(not DecodeResolutionMessage(Original,M),'Malformed packet accepted: '+Original);
    Check(not DecodeResolutionMessage(StringOfChar('x',8193),M),'Oversized packet accepted');
    List:=nil;D:=Default(TDisplayMode);D.Width:=1280;D.Height:=720;D.PixelWidth:=2560;D.PixelHeight:=1440;
    D.NativeId:=2;D.RefreshRate:=30;AddDisplayMode(List,D,2);
    D.NativeId:=3;D.RefreshRate:=60;AddDisplayMode(List,D,2);
    Check((Length(List)=1) and (List[0].NativeId=2),'Current refresh rate discarded');
    D.PixelWidth:=1280;D.PixelHeight:=720;AddDisplayMode(List,D,2);
    Check(Length(List)=2,'Retina and ordinary modes conflated');
    Order:=OrderedDisplayModeIndices(List,Default(TDisplayMode),False,DefaultIndex);
    Check((Length(Order)=1) and (Order[0]=0),'Duplicate logical menu dimensions');
    Order:=OrderedDisplayModeIndices(List,List[1],True,DefaultIndex);
    Check((Length(Order)=0) and (DefaultIndex=1),'Duplicate of pinned default');
    D.Width:=1920;D.Height:=1080;D.PixelWidth:=3840;D.PixelHeight:=2160;
    D.NativeId:=4;AddDisplayMode(List,D,2);
    D.PixelWidth:=5760;D.PixelHeight:=3240;D.NativeId:=5;AddDisplayMode(List,D,2);
    Order:=OrderedDisplayModeIndices(List,List[0],True,DefaultIndex);
    Check((Length(Order)=1) and (Order[0]=3),'Retina variants duplicate menu entry');
    WriteLn('PASS resolution catalog, Retina, mode selection, roles, acknowledgements, stale modes, errors, timeout and restoration');
  finally Viewer.Free;Receiver.Free;Hold:=nil;A.Free;R.Free;end;
end.
