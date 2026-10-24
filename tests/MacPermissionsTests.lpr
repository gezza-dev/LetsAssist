program MacPermissionsTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Interfaces, Forms, Controls, Classes, SysUtils, ExtCtrls, StdCtrls,
  Graphics, Types, Math, LCLType, CocoaAll, MacGraphicControlHint, MacMainForm, MacScreenCapture, MacPermissionsPanel, SettingsPanel,
  LetsAssistSettingsStore, LetsAssistStrings, LetsAssistTheme, MacAppearance, MacControlMetrics;
type
  TTestForm=class(TLetsAssistMacForm)
  protected procedure DoCreate;override;
  end;
  TPermissionFixture=class
    Form:TTestForm;
    Settings:TLetsAssistSettingsPanel;
    States:TMacPermissionsSnapshot;
    Reads,Opens:Integer;
    Last:TMacPermission;
    FailRead,FailOpen:Boolean;
    function Read:TMacPermissionsSnapshot;
    function Open(P:TMacPermission):Boolean;
    procedure ShowPage(Sender:TObject);
    procedure DrawMenu(Control:TWinControl;Index:Integer;ARect:TRect;State:TOwnerDrawState);
  end;
procedure TTestForm.DoCreate;begin end;
function TPermissionFixture.Read:TMacPermissionsSnapshot;
begin Inc(Reads);if FailRead then raise Exception.Create('fixture unavailable');Result:=States;end;
function TPermissionFixture.Open(P:TMacPermission):Boolean;
begin Inc(Opens);Last:=P;Result:=not FailOpen;end;
procedure TPermissionFixture.ShowPage(Sender:TObject);
begin Form.HomePanel.Visible:=False;Settings.ShowPage(spPermissions);end;
procedure Check(B:Boolean;const S:string);
begin if not B then raise Exception.Create(S);end;
procedure TPermissionFixture.DrawMenu(Control:TWinControl;Index:Integer;ARect:TRect;State:TOwnerDrawState);
begin
 Form.SettingsMenuDrawItem(Control,Index,ARect,State);
 Check(Form.SettingsMenu.Canvas.Font.Color=Form.SettingsMenu.Font.Color,'Settings text must retain its base colour');
 { Hovered rows are also bold; selection must always retain that emphasis. }
 if odSelected in State then
  Check(fsBold in Form.SettingsMenu.Canvas.Font.Style,'Selected Settings text must remain bold');
end;
procedure CheckHeaderIcon(Form:TTestForm;Shot:TBitmap;HomeIcon:Boolean;Hint:TMacGraphicControlHint);
var Origin:TPoint;X,Y,D:Integer;Pixel:TColor;Expected:string;NativeText:NSString;
 function InkDistance(C:TColor):Integer;
 begin Result:=Abs(Red(C)-$D4)+Abs(Green(C)-$D8)+Abs(Blue(C)-$DC);end;
begin
 Origin:=Form.SettingsButton.ClientToParent(Point(0,0),Form);
 X:=Origin.X+Form.SettingsButton.Width div 2;Y:=Origin.Y+Form.SettingsButton.Height div 2;
 D:=Min(Form.SettingsButton.Width,Form.SettingsButton.Height)-2;
 Pixel:=ColorToRGB(Shot.Canvas.Pixels[X,Y]);
 if HomeIcon then begin
  Check(InkDistance(Pixel)<=30,'Settings must display the home icon');
  Expected:=StrMainPageButton;
 end
 else begin
  Check(InkDistance(Pixel)>100,'Main page must display the gear centre hole');
  Check(InkDistance(ColorToRGB(Shot.Canvas.Pixels[X+Round(D*0.19),Y]))<=30,'Gear body is missing');
  Expected:=StrSettingsButton;
 end;
 Check(Form.SettingsButton.AccessibleName=Expected,'Header icon accessibility name');
 Check(Form.SettingsButton.Hint=Expected,'Header icon tooltip must follow page');
 Hint.Refresh;
 Check(Assigned(Hint.NativeView),'Header icon native tooltip area missing');
 NativeText:=Hint.NativeOwner.view_stringForToolTip_point_userData(
  Hint.NativeView,Hint.NativeTag,NSMakePoint(0,0),nil);
 Check(Assigned(NativeText) and (StrPas(NativeText.UTF8String)=Expected),'Cocoa tooltip must read current page text');
 Check(Form.SettingsButton.Caption='','Old vertical dots caption remains');
end;
procedure CheckLayout(Parent:TWinControl);
var I:Integer;C:TControl;
begin
 for I:=0 to Parent.ControlCount-1 do begin
  C:=Parent.Controls[I];
  Check((C.Left>=0) and (C.Top>=0) and (C.Left+C.Width<=Parent.ClientWidth+1) and
   (C.Top+C.Height<=Parent.ClientHeight+1),C.Name+' is clipped: '+
   IntToStr(C.Left)+','+IntToStr(C.Top)+' '+IntToStr(C.Width)+'x'+IntToStr(C.Height)+
   ' in '+IntToStr(Parent.ClientWidth)+'x'+IntToStr(Parent.ClientHeight));
  if C is TWinControl then CheckLayout(TWinControl(C));
 end;
end;
procedure CheckMenuSelection(Form:TTestForm;Scale:Integer);
var Shot:TBitmap;Origin:TPoint;R:TRect;X,Y,Pass,SX,SY,Closest:Integer;Pixel,Corner,Background:TColor;
 function Distance(A,B:TColor):Integer;
 begin Result:=Abs(Red(A)-Red(B))+Abs(Green(A)-Green(B))+Abs(Blue(A)-Blue(B));end;
begin
 Check(not (lboDrawFocusRect in Form.SettingsMenu.Options),'Duplicate native Settings focus outline');
 for Pass:=0 to 1 do begin
  if Pass=0 then Form.SettingsMenu.SetFocus else Form.FullDiskPermissionButton.SetFocus;
  Form.SettingsMenu.Invalidate;Application.Idle(False);Application.ProcessMessages;
  R:=Form.SettingsMenu.ItemRect(Form.SettingsMenu.ItemIndex);
  { Cocoa ItemRect reports the inset cell; owner drawing spans the row. }
  R.Left:=0;R.Right:=Form.SettingsMenu.ClientWidth;
  Origin:=Form.SettingsMenu.ClientToParent(Point(0,0),Form);
  Shot:=Form.GetFormImage;
  try
   X:=Origin.X+(R.Left+R.Right) div 2;Y:=Origin.Y+R.Top+3*Scale;
   Shot.SaveToFile('artifacts/macos-arm64/settings-selection.bmp');
   Pixel:=ColorToRGB(Shot.Canvas.Pixels[X,Y]);
   { Native antialiasing blends a thin stroke with the page background. }
   Check((Abs(Red(Pixel)-Red(FIELD_FOCUS_COLOR))<=20) and
    (Abs(Green(Pixel)-Green(FIELD_FOCUS_COLOR))<=20) and
    (Abs(Blue(Pixel)-Blue(FIELD_FOCUS_COLOR))<=20),'Selected Settings outline colour');
   Corner:=ColorToRGB(Shot.Canvas.Pixels[Origin.X+R.Left+4*Scale,Y]);
   Background:=ColorToRGB(Shot.Canvas.Pixels[Origin.X+1,Origin.Y+(R.Top+R.Bottom) div 2]);
   Check(Distance(Corner,Background)<Distance(Pixel,Background),'Settings outline must have rounded corners');
   Closest:=MaxInt;
   for SY:=Origin.Y+R.Top+10*Scale to Origin.Y+R.Bottom-10*Scale do
    for SX:=Origin.X+20*Scale to Origin.X+R.Right-10*Scale do
     Closest:=Min(Closest,Distance(ColorToRGB(Shot.Canvas.Pixels[SX,SY]),ColorToRGB(Form.SettingsMenu.Font.Color)));
   Check(Closest<=30,'Selected Settings text must retain its base colour');
  finally Shot.Free;end;
 end;
end;
var F:TPermissionFixture;Binding:TMacPermissionsPanel;HeaderHint:TMacGraphicControlHint;Dir:string;G:TGUID;
  I,Theme,Scale:Integer;P:TMacPermission;Buttons:array[TMacPermission] of TButton;
  Before:TControl;Opens:Integer;Image:TBitmap;
begin
 try
  Application.Initialize;NSApp.finishLaunching;
  CreateGUID(G);Dir:=GetTempDir+'LetsAssistPermissions-'+GUIDToString(G);ForceDirectories(Dir);
  SettingsDirectoryTestOverride:=Dir;EnableUnifiedSettings(Dir);
  F:=TPermissionFixture.Create;Binding:=nil;HeaderHint:=nil;
  try
   F.Form:=TTestForm.Create(nil);F.Settings:=TLetsAssistSettingsPanel.CreateBound(F.Form,F.Form.SettingsPanel);
   F.Form.SettingsMenu.OnDrawItem:=@F.DrawMenu;
   F.Form.ElevationBanner.Visible:=False;F.Form.HeaderArea.Height:=F.Form.HeaderPanel.Height;
   F.Form.Show;Application.ProcessMessages;
   HeaderHint:=TMacGraphicControlHint.CreateBound(F.Form,F.Form.SettingsButton);
   Binding:=TMacPermissionsPanel.CreateBound(F.Form,@F.Read,@F.Open,@F.ShowPage);
   Check(F.Reads=1,'Initial permissions must be checked');Check(F.Opens=0,'Startup requested permissions');
   Check((F.Form.SettingsMenu.Items.Count=6) and
     (F.Form.SettingsMenu.Items[5]=StrPermissionsTitle),'Permissions must follow Diagnostics only on Mac');
   Buttons[mpAccessibility]:=F.Form.AccessibilityPermissionButton;
   Buttons[mpScreenRecording]:=F.Form.ScreenRecordingPermissionButton;
   Buttons[mpFullDisk]:=F.Form.FullDiskPermissionButton;
   F.Form.RemoteCombo.Text:='fixture.example';
   for I:=0 to 7 do begin
    for P:=Low(P) to High(P) do
     if (I and (1 shl Ord(P)))<>0 then F.States[P]:=mpsEnabled else F.States[P]:=mpsDisabled;
    Binding.Refresh;
    Check(F.Form.ReceivePermissionsPanel.Visible=(I<>7),'Get help warning mismatch');
    Check((F.Form.IdField.Visible=(I=7)) and (F.Form.LocalPasswordField.Visible=(I=7)) and
      (F.Form.CopyDetailsLabel.Visible=(I=7)),'Original Get help controls not restored/hidden');
    Check(F.Form.RemoteCombo.Text='fixture.example','Assistant target changed with permissions');
   end;
   F.States[mpFullDisk]:=mpsUnknown;Binding.Refresh;
   Check(F.Form.ReceivePermissionsPanel.Visible and
    (F.Form.FullDiskPermissionStatus.Caption=StrPermissionUnknown),'Unknown disk access must not be claimed as granted');
   F.Form.ShowPermissionsButton.Click;
   Check(F.Form.SettingsPanel.Visible and not F.Form.HomePanel.Visible and
    (F.Form.SettingsPages.PageIndex=5),'Home button did not open Permissions');
   Opens:=F.Opens;
   for P:=Low(P) to High(P) do begin
    Buttons[P].Click;Check((F.Last=P) and (F.Opens=Opens+Ord(P)+1),'Wrong native permission destination');
   end;
   F.FailOpen:=True;Buttons[mpFullDisk].Click;
   Check(F.Form.FullDiskPermissionStatus.Caption=StrPermissionOpenFailed,'Opening error hidden');F.FailOpen:=False;
   F.FailRead:=True;Binding.Refresh;
   Check(F.Form.ReceivePermissionsPanel.Visible and
    (F.Form.AccessibilityPermissionStatus.Caption=StrPermissionUnknown),'Read failure must be conservative');F.FailRead:=False;
   for P:=Low(P) to High(P) do F.States[P]:=mpsEnabled;
   Binding.Refresh;Check(not F.Form.ReceivePermissionsPanel.Visible,'Grant change not reflected');
   F.States[mpAccessibility]:=mpsDisabled;Binding.Refresh;
   Check(F.Form.ReceivePermissionsPanel.Visible,'Permission revocation not reflected');
   for Scale:=1 to 2 do begin
    if Scale=2 then begin
     F.Form.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,F.Form.Width,F.Form.Width*2);F.Form.GuiResized(nil);
    end;
    for Theme:=0 to 1 do begin
     SetMacApplicationAppearance(Theme);SetApplicationTheme(Theme);ApplyTheme(F.Form);
     F.Form.GuiResized(nil);ApplyMacTextFocusStyle(F.Form);
     F.Settings.ShowPage(spPermissions);Application.Idle(False);Application.ProcessMessages;
     CheckLayout(F.Form.PermissionsContent);
     F.Settings.Visible:=False;F.Form.HomePanel.Visible:=True;
     Application.Idle(False);Application.ProcessMessages;F.Form.GuiResized(nil);
     Check(F.Form.ShowPermissionsButton.Width=F.Form.IdField.Width,'Home button must keep field width: '+IntToStr(F.Form.ShowPermissionsButton.Width)+' vs '+IntToStr(F.Form.IdField.Width)+' panel '+IntToStr(F.Form.ReceivePermissionsPanel.Width));
     Check(F.Form.ShowPermissionsButton.Height=F.Form.ConnectButton.Height,'Home button must keep Connect height');
     CheckLayout(F.Form.ReceivePermissionsPanel);
     Check((F.Form.ReceivePermissionsTitle.Top<F.Form.ReceivePermissionsMessage.Top) and
      (F.Form.ReceivePermissionsMessage.Top<F.Form.ShowPermissionsButton.Top),'Home warning order');
     Image:=F.Form.GetFormImage;
     try CheckHeaderIcon(F.Form,Image,False,HeaderHint);
      Image.SaveToFile('artifacts/macos-arm64/permissions-home-'+IntToStr(Scale)+'-'+IntToStr(Theme)+'.bmp');
     finally Image.Free;end;
     F.Form.HomePanel.Visible:=False;F.Settings.ShowPage(spPermissions);
     Application.Idle(False);Application.ProcessMessages;
     CheckMenuSelection(F.Form,Scale);
     for P:=Low(P) to High(P) do begin
      Check(NSButton(Buttons[P].Handle).cell.className.isEqualToString(
       NSButton(F.Form.ConnectButton.Handle).cell.className),'Permission button style differs');
      Check((Buttons[P].Height=34*Scale) and (Buttons[P].Width=176*Scale),'Permission button logical DPI bounds');
     end;
     Image:=F.Form.GetFormImage;
     try CheckHeaderIcon(F.Form,Image,True,HeaderHint);
      Image.SaveToFile('artifacts/macos-arm64/permissions-'+IntToStr(Scale)+'-'+IntToStr(Theme)+'.bmp');
     finally Image.Free;end;
    end;
   end;
   Check(F.Form.ProjectRelaysMemo.ReadOnly,'Unrelated relay controls changed');
   WriteLn('PASS Permissions: all 8 grant combinations, unknown/error, grant/revocation refresh, no startup prompts, Get help navigation, 3 button routes, themes and 96/192 DPI layout');
  finally HeaderHint.Free;Binding.Free;F.Settings.Free;F.Form.Free;F.Free;end;
  DeleteFile(Dir+'/settings.json');RemoveDir(Dir);
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
