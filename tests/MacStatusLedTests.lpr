program MacStatusLedTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Interfaces, CocoaAll, Forms, Controls, SysUtils, Types, ExtCtrls,
  MacMainForm, MacGraphicControlHint, GuiStatusLed, LetsAssistStrings;
type TTestForm=class(TLetsAssistMacForm)
protected procedure DoCreate;override;
end;
procedure TTestForm.DoCreate;
begin { Original LFM without network/settings/Keychain side effects. } end;
procedure Check(Value:Boolean;const Text:string);
begin if not Value then raise Exception.Create(Text);end;
function HintText(H:TMacGraphicControlHint):string;
var S:NSString;
begin
 S:=H.NativeOwner.view_stringForToolTip_point_userData(H.NativeView,H.NativeTag,NSMakePoint(0,0),nil);
 if Assigned(S) then Result:=string(S.UTF8String) else Result:='';
end;
procedure CheckRect(H:TMacGraphicControlHint;Box:TPaintBox);
var R:NSRect;P:TPoint;ExpectedY:Double;
begin
 H.Refresh;R:=H.NativeRect;P:=Box.ClientToParent(Point(0,0));
 ExpectedY:=P.Y;
 if not H.NativeView.isFlipped then ExpectedY:=H.NativeView.bounds.size.height-P.Y-Box.Height;
 Check((Round(R.origin.x)=P.X) and (Round(R.origin.y)=Round(ExpectedY)) and
  (Round(R.size.width)=Box.Width) and (Round(R.size.height)=Box.Height),'Native tooltip must cover only the original LED at current DPI');
end;
var F:TTestForm;P:TPoint;C:TControl;A,B:TMacGraphicControlHint;
  PainterA,PainterB:TSmoothStatusLed;TagA,TagB:NSToolTipTag;Scale,I:Integer;
  Box:TPaintBox;Temporary:TMacGraphicControlHint;Owner:TGraphicHintOwner;View:NSView;Tag:NSToolTipTag;
begin
 Application.Initialize;NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular);NSApp.finishLaunching;
 F:=TTestForm.Create(nil);
 try
  F.Show;Application.ProcessMessages;
  P:=F.RendezvousLed.ClientToScreen(Point(F.RendezvousLed.Width div 2,F.RendezvousLed.Height div 2));
  C:=FindControlAtPosition(P,True);Check(C=F.RendezvousLed,'Original LED hit area');
  Check(F.RendezvousLed.ShowHint and F.LanPeerLed.ShowHint,'Original LFM hints disabled');
  PainterA:=TSmoothStatusLed.CreateBound(F,F.RendezvousLed);PainterB:=TSmoothStatusLed.CreateBound(F,F.LanPeerLed);
  A:=TMacGraphicControlHint.CreateBound(F,F.RendezvousLed);B:=TMacGraphicControlHint.CreateBound(F,F.LanPeerLed);
  try
   Check(not F.RendezvousLed.ShowHint and not F.LanPeerLed.ShowHint,'Duplicate LCL hint not suppressed');
   UpdateConnectionLed(F.RendezvousLed,PainterA,False,StrRendezvousReady,StrRendezvousUnavailable);
   UpdateConnectionLed(F.LanPeerLed,PainterB,False,StrLanPeerReady,StrLanPeerUnavailable);
   Check((HintText(A)=StrRendezvousUnavailable) and (HintText(B)=StrLanPeerUnavailable),'Original unavailable texts');
   TagA:=A.NativeTag;TagB:=B.NativeTag;
   UpdateConnectionLed(F.RendezvousLed,PainterA,True,StrRendezvousReady,StrRendezvousUnavailable);
   UpdateConnectionLed(F.LanPeerLed,PainterB,True,StrLanPeerReady,StrLanPeerUnavailable);
   for I:=1 to 30 do begin A.Refresh;B.Refresh;end;
   Check((A.NativeTag=TagA) and (B.NativeTag=TagB),'Polling must not restart native hover delay');
   Check((HintText(A)=StrRendezvousReady) and (HintText(B)=StrLanPeerReady),'Tooltip must read current status without cached text');
   for Scale:=1 to 3 do begin
    F.AutoAdjustLayout(lapAutoAdjustForDPI,F.PixelsPerInch,Scale*96,F.Width,Round(F.Width*Scale*96/F.PixelsPerInch));
    Application.ProcessMessages;A.Refresh;B.Refresh;
    CheckRect(A,F.RendezvousLed);CheckRect(B,F.LanPeerLed);
    Check(not NSIntersectsRect(A.NativeRect,B.NativeRect),'LED tooltips overlap');
   end;
   F.AutoAdjustLayout(lapAutoAdjustForDPI,F.PixelsPerInch,96,F.Width,Round(F.Width*96/F.PixelsPerInch));
   Application.ProcessMessages;CheckRect(A,F.RendezvousLed);CheckRect(B,F.LanPeerLed);
   F.Width:=F.Width+120;Application.ProcessMessages;CheckRect(A,F.RendezvousLed);CheckRect(B,F.LanPeerLed);
   Application.ShowHint:=False;Check(HintText(A)='','Global hint disable ignored');Application.ShowHint:=True;
   F.RendezvousLed.Visible:=False;A.Refresh;Check(A.NativeView=nil,'Hidden LED kept native hover area');
   F.RendezvousLed.Visible:=True;A.Refresh;Check(HintText(A)=StrRendezvousReady,'Show after hide lost tooltip');
  finally A.Free;B.Free;PainterA.Free;PainterB.Free;end;
  Check(F.RendezvousLed.ShowHint and F.LanPeerLed.ShowHint,'Unbind must restore original ShowHint');
  Box:=TPaintBox.Create(F);Box.Parent:=F.StatusPanel;Box.SetBounds(100,8,12,12);Box.Hint:='fixture';Box.ShowHint:=True;
  Temporary:=TMacGraphicControlHint.CreateBound(nil,Box);
  Owner:=TGraphicHintOwner(Temporary.NativeOwner.retain);View:=NSView(Temporary.NativeView.retain);Tag:=Temporary.NativeTag;
  Box.Free;Check(Temporary.NativeView=nil,'Destroyed control left a tooltip registration');
  Temporary.Free;
  Check(Owner.view_stringForToolTip_point_userData(View,Tag,NSMakePoint(0,0),nil)=nil,'Late native callback accesses destroyed control');
  Owner.release;View.release;
  WriteLn('PASS original LED tooltip texts, live red/green state, stable native tags, separate bounds at 96/192/288 DPI, resize, hide/show, global disable and safe teardown');
 finally F.Free;end;
end.
