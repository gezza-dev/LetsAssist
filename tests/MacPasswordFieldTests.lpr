program MacPasswordFieldTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Classes, GuiPageScrollBar, Types, LCLType, LCLIntf, GuiPasswordEntry, GuiDiagnosticSharing, LetsAssistDiagnosticSettings, GuiLayout, CocoaWSForms, Interfaces, Forms, Controls, ExtCtrls, StdCtrls, SysUtils, Graphics, CocoaAll, MacOSAll, MacMainForm, ShellMetrics, MacControlMetrics, LetsAssistTheme, MacAppearance, MacGraphicControlHint;
type TTestForm=class(TLetsAssistMacForm)
  public Clicks:Integer;
    procedure ObserveClick(Sender:TObject);
    procedure MinimizeAfterFocus(Data:PtrInt);
  protected procedure DoCreate; override;
end;
procedure TTestForm.ObserveClick(Sender:TObject);
begin Inc(Clicks);end;
procedure TTestForm.MinimizeAfterFocus(Data:PtrInt);
begin MinimizeForm(Self);end;
procedure TTestForm.DoCreate;
begin { Load the real LFM without network, Keychain or session side effects. } end;
procedure Check(Value:Boolean; const Detail:string);
begin if not Value then raise Exception.Create(Detail); end;
procedure CheckDiagnosticSettings(F:TTestForm);
var Binding:TDiagnosticSharingControls;Root,Path:string;ID:TGUID;
begin
 CreateGUID(ID);Root:=IncludeTrailingPathDelimiter(GetTempDir)+'LetsAssistDiagnosticSettings-'+GUIDToString(ID);
 ForceDirectories(Root);Path:=Root+'/diagnostics-v1.txt';
 Binding:=TDiagnosticSharingControls.Create(F.SendDiagnosticLogsCheck,F.SendDiagnosticLogsLabel,nil,Path);
 try
  Check(not F.SendDiagnosticLogsCheck.Checked,'Diagnostic default must be disabled');
  F.SendDiagnosticLogsCheck.Enabled:=True;
  F.SendDiagnosticLogsLabel.OnClick(F.SendDiagnosticLogsLabel);
  Check(F.SendDiagnosticLogsCheck.Checked and LoadDiagnosticSharing(Path),'Diagnostic label must save enabled preference');
  F.SendDiagnosticLogsCheck.Enabled:=False;
  F.SendDiagnosticLogsLabel.OnClick(F.SendDiagnosticLogsLabel);
  Check(F.SendDiagnosticLogsCheck.Checked,'Disabled diagnostic preference changed');
 finally Binding.Free;end;
 Binding:=TDiagnosticSharingControls.Create(F.SendDiagnosticLogsCheck,F.SendDiagnosticLogsLabel,nil,Path);
 try
  Check(F.SendDiagnosticLogsCheck.Checked,'Diagnostic preference was not restored');
  F.SendDiagnosticLogsCheck.Checked:=False;
  Check(not LoadDiagnosticSharing(Path),'Diagnostic opt-out was not saved');
 finally Binding.Free;end;
 DeleteFile(Root+'/settings.json');DeleteFile(Path);RemoveDir(Root);
 WriteLn('PASS diagnostic original controls: default off, label toggle, disabled session guard, persisted opt-in and opt-out');
end;
function FocusBorder(Field:TWinControl):NSView;
var Views:NSArray;I:Integer;V:NSView;
begin
  Result:=nil;Views:=NSView(Field.Handle).subviews;
  for I:=0 to Integer(Views.count)-1 do begin
    V:=NSView(Views.objectAtIndex(I));
    if V.isKindOfClass(NSClassFromString(NSSTR('TThinFocusView'))) then Exit(V);
  end;
end;
procedure CheckSettingsButtons(F:TTestForm;Scale:Integer);
const Names:array[0..5] of string=('SavePortButton','SaveNetworkButton',
  'VerifyButton','SaveProxyButton','SaveRelaysButton','OpenLogButton');
  Widths:array[0..5] of Integer=(120,120,120,120,88,220);
var I:Integer;B:TButton;R:NSRect;
begin
  for I:=Low(Names) to High(Names) do begin
    B:=F.FindComponent(Names[I]) as TButton;
    Check((B.Width=Widths[I]*Scale) and (B.Height=34*Scale),
      Names[I]+' must retain Windows logical bounds: '+IntToStr(B.Width)+'x'+IntToStr(B.Height));
    R:=NSView(B.Handle).frame;
    Check((Round(R.size.width)=B.Width) and (Round(R.size.height)=B.Height),
      Names[I]+' native bounds must match LCL at each DPI');
    Check(NSButton(B.Handle).cell.className.isEqualToString(NSButton(F.ConnectButton.Handle).cell.className),
      Names[I]+' must use the Connect painter');
    B.OnClick:=@F.ObserveClick;F.Clicks:=0;
    NSButton(B.Handle).performClick(nil);
    Check(F.Clicks=1,Names[I]+' action must survive styling');
    B.Enabled:=False;
    Check(not NSButton(B.Handle).cell.isEnabled,Names[I]+' disabled state');
    B.Enabled:=True;
  end;
end;
procedure CheckProxyEditors(F:TTestForm);
const Names:array[0..3] of string=('ProxyHost','ProxyPort','ProxyUser','ProxyPassword');
var I,J:Integer;E:TEdit;N:NSTextField;Editor:NSText;
begin
  F.HomePanel.Visible:=False;F.SettingsPanel.Visible:=True;
  F.SettingsPages.PageIndex:=2;
  Application.ProcessMessages;
  for J:=1 to 2 do
    for I:=Low(Names) to High(Names) do begin
      E:=F.FindComponent(Names[I]) as TEdit;
      E.Enabled:=True;E.ReadOnly:=False;E.SetFocus;
      Application.Idle(False);Application.ProcessMessages;
      N:=NSTextField(E.Handle);Editor:=N.currentEditor;
      Check(not N.drawsBackground,Names[I]+' native background');
      Check(Assigned(Editor),Names[I]+' must receive focus');
      Check(Editor.superview.isKindOfClass(NSClipView),Names[I]+' editor clip');
      Check(not NSClipView(Editor.superview).drawsBackground,
        Names[I]+' must be transparent from its first focus');
      Check(Editor.isEditable,Names[I]+' must remain editable');
      Check(Assigned(FocusBorder(TPanel(E.Parent))) and
        not FocusBorder(TPanel(E.Parent)).isHidden,Names[I]+' thin focus border');
    end;
  Check(N.isKindOfClass(NSSecureTextField),'Proxy password must stay secure');
  F.SettingsPanel.Visible:=False;F.HomePanel.Visible:=True;
  F.RemoteCombo.SetFocus;
end;
function NativePixel(View:NSView;X,Y:Integer):TColor;
var Rep:NSBitmapImageRep;C:NSColor;ScaleX,ScaleY:Double;
begin
  Rep:=View.bitmapImageRepForCachingDisplayInRect(View.bounds);
  Check(Assigned(Rep),'Native theme capture');
  View.cacheDisplayInRect_toBitmapImageRep(View.bounds,Rep);
  ScaleX:=Rep.pixelsWide/View.bounds.size.width;
  ScaleY:=Rep.pixelsHigh/View.bounds.size.height;
  C:=Rep.colorAtX_y(Round(X*ScaleX),Round(Y*ScaleY)).colorUsingColorSpaceName(NSCalibratedRGBColorSpace);
  Result:=RGBToColor(Round(C.redComponent*255),Round(C.greenComponent*255),Round(C.blueComponent*255));
end;
procedure CheckSettingsIconHover(F:TTestForm);
var Hint:TMacGraphicControlHint;Idle,Hovered,Restored:TColor;Page,Theme:Integer;
  function Surface:TColor;
  begin
    F.SettingsButton.Repaint;Application.ProcessMessages;
    Result:=NativePixel(NSView(F.SettingsIconArea.Handle),
      F.SettingsButton.Left+F.SettingsButton.Width div 2,
      F.SettingsButton.Top+F.SettingsButton.Height-4);
  end;
begin
  Hint:=TMacGraphicControlHint.CreateBound(F,F.SettingsButton);
  try
    for Theme:=0 to 1 do begin
      SetMacApplicationAppearance(Theme);SetApplicationTheme(Theme);ApplyTheme(F);
      for Page:=0 to 1 do begin
        F.SettingsPanel.Visible:=Page=1;F.HomePanel.Visible:=Page=0;
        Hint.Refresh;Hint.NativeOwner.mouseExited(nil);Idle:=Surface;
        Hint.NativeOwner.mouseEntered(nil);Hovered:=Surface;
        Check(Idle<>Hovered,'Settings icon must visibly react to native hover, page '+IntToStr(Page));
        Hint.NativeOwner.mouseExited(nil);Restored:=Surface;
        Check(Restored=Idle,'Settings icon must restore idle surface on exit');
      end;
    end;
  finally Hint.Free;F.SettingsPanel.Visible:=False;F.HomePanel.Visible:=True;end;
  WriteLn('PASS native Settings/Home icon hover and exit, both themes');
end;
function SameRenderedColor(A,B:TColor):Boolean;
begin
  { Colour-space round trips may differ by one 8-bit step, especially in dark colours. }
  Result:=(Abs(Red(A)-Red(B))<=1) and (Abs(Green(A)-Green(B))<=1) and
    (Abs(Blue(A)-Blue(B))<=1);
end;
procedure CheckSettingsScrolling(F:TTestForm);
const Pages:array[0..4] of string=('General','Network','Proxy','Relays','Diagnostics');
var Binding:TPageScrollBar;Page:TScrollBox;Bar:TPaintBox;Content:TControl;
  Theme,I,Y,Marks,Before,Inputs,ArrowTop,ArrowBottom:Integer;Key:Word;
  procedure ArrowPixels(out Top,Bottom:Integer);
  var View:NSView;Rep:NSBitmapImageRep;C:NSColor;X,Y,K,Mark:Integer;
    ScaleX,ScaleY:Double;Color:TColor;
  begin
    View:=NSView(Bar.Parent.Handle);
    Rep:=View.bitmapImageRepForCachingDisplayInRect(View.bounds);
    View.cacheDisplayInRect_toBitmapImageRep(View.bounds,Rep);
    ScaleX:=Rep.pixelsWide/View.bounds.size.width;
    ScaleY:=Rep.pixelsHigh/View.bounds.size.height;
    Top:=0;Bottom:=0;
    for K:=0 to 1 do
      for Y:=0 to Bar.Width-1 do
        for X:=0 to Bar.Width-1 do begin
          if K=0 then Mark:=Y else Mark:=Bar.Height-Bar.Width+Y;
          C:=Rep.colorAtX_y(Round((Bar.Left+X)*ScaleX),
            Round((Bar.Top+Mark)*ScaleY)).colorUsingColorSpaceName(NSCalibratedRGBColorSpace);
          Color:=RGBToColor(Round(C.redComponent*255),Round(C.greenComponent*255),Round(C.blueComponent*255));
          if (Abs(Red(Color)-Red(Page.Color))>16) or
            (Abs(Green(Color)-Green(Page.Color))>16) or
            (Abs(Blue(Color)-Blue(Page.Color))>16) then
            if K=0 then Inc(Top) else Inc(Bottom);
        end;
  end;
  procedure CheckArrows;
  var Top,Bottom:Integer;
  begin
    ArrowPixels(Top,Bottom);
    Check((Top=ArrowTop) and (Bottom=ArrowBottom),Pages[I]+
      ' arrow size changed after scrolling: '+IntToStr(ArrowTop)+'/'+IntToStr(ArrowBottom)+
      ' -> '+IntToStr(Top)+'/'+IntToStr(Bottom));
  end;
  procedure NativeWheel(Control:TWinControl;Editing:Boolean);
  var CG:CGEventRef;Event:NSEvent;View:NSView;
  begin
    { A private event sent only to the fixture's native view; never CGEventPost. }
    CG:=CGEventCreateScrollWheelEvent(nil,kCGScrollEventUnitLine,1,-1);
    try
      Event:=NSEvent.eventWithCGEvent(CG);View:=NSView(Control.Handle);
      if Control is TMemo then View:=NSScrollView(View).documentView
      else if Editing and View.isKindOfClass(NSTextField) and
        Assigned(NSTextField(View).currentEditor) then View:=NSView(NSTextField(View).currentEditor);
      Check(Assigned(View),Control.Name+' native wheel target missing');
      View.scrollWheel(Event);
      NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.15));
      Application.ProcessMessages;
    finally CFRelease(CG);end;
  end;
  procedure CheckInputs(Parent:TWinControl);
  var J,Selected:Integer;Control:TWinControl;Saved:string;MemoY:Double;
  begin
    for J:=0 to Parent.ControlCount-1 do
      if Parent.Controls[J] is TWinControl then begin
        Control:=TWinControl(Parent.Controls[J]);
        if (Control is TCustomEdit) or (Control is TComboBox) then begin
          Inc(Inputs);Control.Enabled:=True;
          if (Control is TComboBox) and (TComboBox(Control).Items.Count=0) then begin
            TComboBox(Control).Items.Add('First fixture item');
            TComboBox(Control).Items.Add('Second fixture item');
          end;
          F.SettingsMenu.SetFocus;Application.ProcessMessages;
          Key:=VK_HOME;Page.OnKeyDown(Page,Key,[]);
          Saved:='';Selected:=-1;MemoY:=0;
          if Control is TCustomEdit then Saved:=TCustomEdit(Control).Text;
          if Control is TComboBox then Selected:=TComboBox(Control).ItemIndex;
          if Control is TMemo then MemoY:=NSScrollView(Control.Handle).contentView.bounds.origin.y;
          NativeWheel(Control,False);
          Check(Content.Top<0,Control.Name+' must let the page scroll on hover');
          if Control is TCustomEdit then Check(TCustomEdit(Control).Text=Saved,
            Control.Name+' hover wheel changed text');
          if Control is TComboBox then Check(TComboBox(Control).ItemIndex=Selected,
            Control.Name+' hover wheel changed selection');
          if Control is TMemo then Check(NSScrollView(Control.Handle).contentView.bounds.origin.y=MemoY,
            Control.Name+' unfocused memo consumed the wheel');
          if Control=F.CustomRelaysMemo then begin
            for Selected:=1 to 60 do F.CustomRelaysMemo.Lines.Add('wss://relay.example');
          end;
          Key:=VK_HOME;Page.OnKeyDown(Page,Key,[]);
          Control.SetFocus;Application.ProcessMessages;
          if Control is TCustomEdit then
            Check(Control.Focused,Control.Name+' LCL focus missing');
          if Control=F.CustomRelaysMemo then
            NSScrollView(Control.Handle).documentView.scrollPoint(NSMakePoint(0,0));
          Before:=Content.Top;NativeWheel(Control,True);
          if Control is TCustomEdit then
            Check(Control.Focused,Control.Name+' wheel must preserve focus');
          if Control=F.CustomRelaysMemo then begin
            Check(Content.Top=Before,'Focused custom relay memo must not scroll the page');
            Check(NSScrollView(Control.Handle).contentView.bounds.origin.y>MemoY,
              'Focused custom relay memo must scroll internally');
            F.CustomRelaysMemo.Text:=Saved;
          end;
          F.SettingsMenu.SetFocus;Application.ProcessMessages;
          Key:=VK_HOME;Page.OnKeyDown(Page,Key,[]);
          NativeWheel(Control,False);
          Check(Content.Top<0,Control.Name+' lost-focus wheel must return to the page');
          Control.Enabled:=False;
          Key:=VK_HOME;Page.OnKeyDown(Page,Key,[]);
          NativeWheel(Control,False);
          Check(Content.Top<0,Control.Name+' disabled input must not block page scrolling');
          Control.Enabled:=True;
        end else if (Control is TButton) or (Control is TCheckBox) or
          (Control is TRadioButton) then begin
          Control.Enabled:=True;F.SettingsMenu.SetFocus;Application.ProcessMessages;
          Key:=VK_HOME;Page.OnKeyDown(Page,Key,[]);
          NativeWheel(Control,False);
          Check(Content.Top<0,Control.Name+' hover must not block page scrolling');
        end;
        CheckInputs(Control);
      end;
  end;
begin
  Inputs:=0;
  NSApp.finishLaunching;NSApp.activateIgnoringOtherApps(True);
  TCocoaWSCustomForm.GetWindowFromHandle(F).makeKeyAndOrderFront(nil);
  F.HomePanel.Visible:=False;F.SettingsPanel.Visible:=True;
  for Theme:=0 to 1 do begin
    SetMacApplicationAppearance(Theme);SetApplicationTheme(Theme);ApplyTheme(F);
    for I:=0 to 4 do begin
      F.SettingsPages.PageIndex:=I;
      Page:=F.FindComponent(Pages[I]+'Scroll') as TScrollBox;
      Bar:=F.FindComponent(Pages[I]+'ScrollTrack') as TPaintBox;
      Content:=Page.Controls[0];
      Binding:=TPageScrollBar.CreateBound(F,Page,Bar);
      try
        Content.AutoSize:=False;Content.Height:=2*Page.ClientHeight;
        NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.1));
        Application.ProcessMessages;
        Check(Bar.Visible,'Overflowing '+Pages[I]+' must show its scrollbar');
        ArrowPixels(ArrowTop,ArrowBottom);
        Check((ArrowTop>Bar.Width div 2) and (ArrowBottom>Bar.Width div 2),
          Pages[I]+' scrollbar arrows must remain visible: '+IntToStr(ArrowTop)+'/'+IntToStr(ArrowBottom));
        Marks:=0;
        Y:=Bar.Width+2;
        while Y<Bar.Height-Bar.Width-2 do begin
          if not SameRenderedColor(NativePixel(NSView(Bar.Parent.Handle),
            Bar.Left+Bar.Width div 2,Bar.Top+Y),Page.Color) then Inc(Marks);
          Inc(Y,Bar.Width div 2);
        end;
        Check(Marks>2,Pages[I]+' scrollbar thumb is invisible in theme '+IntToStr(Theme));
        Before:=Content.Top;
        Bar.OnMouseDown(Bar,mbLeft,[],Bar.Width div 2,Bar.Width+2);
        Bar.OnMouseMove(Bar,[ssLeft],Bar.Width div 2,Bar.Height div 2);
        Bar.OnMouseUp(Bar,mbLeft,[],0,0);
        Check(Content.Top<Before,Pages[I]+' thumb drag did not scroll');
        CheckArrows;
        Key:=VK_HOME;Page.OnKeyDown(Page,Key,[]);
        Check(Content.Top=0,Pages[I]+' Home failed');
        Check(not Page.VertScrollBar.Visible,'Native scrollbar must stay hidden');
        CheckInputs(Page);
        CheckArrows;
      finally Binding.Free;end;
    end;
  end;
  F.HomePanel.Visible:=True;F.SettingsPanel.Visible:=False;
  Check(Inputs>=20,'Not all Settings inputs were exercised');
  WriteLn('PASS Settings scroll thumbs in both themes on every page, drag and Home; ',Inputs,
    ' native input wheel checks: hover, focus and focus loss');
end;
procedure CheckRoundedField(Field:TWinControl);
var I,X,Y:Integer;Expected:TColor;Border:NSView;
begin
  Expected:=ColorToRGB(Field.Parent.Color);
  for I:=0 to 3 do begin
    if I mod 2=0 then X:=0 else X:=Field.Width-1;
    if I<2 then Y:=0 else Y:=Field.Height-1;
    Check(SameRenderedColor(NativePixel(NSView(Field.Handle),X,Y),Expected),
      Field.Name+' must not retain a rectangular frame in corner '+IntToStr(I));
  end;
  Border:=FocusBorder(Field);
  Check(Assigned(Border) and not Border.isHidden,Field.Name+' rounded border missing');
  Check(NSEqualRects(Border.frame,NSView(Field.Handle).bounds),Field.Name+' border bounds');
end;
procedure CheckRelayMemoBorders(F:TTestForm);
const Names:array[0..1] of string=('ProjectRelaysMemo','CustomRelaysMemo');
var I:Integer;Memo:TMemo;Scroll:NSScrollView;
begin
  for I:=0 to 1 do begin
    Memo:=F.FindComponent(Names[I]) as TMemo;
    F.SettingsMenu.SetFocus;Application.Idle(False);Application.ProcessMessages;
    Scroll:=NSScrollView(Memo.Handle);
    CheckRoundedField(Memo);
    Check(Scroll.borderType=NSNoBorder,Memo.Name+' must not retain a second native bezel');
    Check(Scroll.documentView.focusRingType=NSFocusRingTypeNone,Memo.Name+' native focus ring');
    Check(SameRenderedColor(NativePixel(Scroll,0,Memo.Height div 2),THEME_FIELD_BORDER),
      Memo.Name+' resting border must match TextBox colour');
    Memo.SetFocus;Application.Idle(False);Application.ProcessMessages;
    Check(Memo.Focused,Memo.Name+' must retain native focus');CheckRoundedField(Memo);
    Check(Blue(NativePixel(Scroll,0,Memo.Height div 2))>
      Red(NativePixel(Scroll,0,Memo.Height div 2)),Memo.Name+' must use the thin blue focus border');
  end;
  F.SettingsMenu.SetFocus;Application.Idle(False);Application.ProcessMessages;
end;
procedure CheckThemeRendering(F:TTestForm);
const Fields:array[0..9] of string=('IdField','LocalPasswordField','RemoteField',
  'ListeningPortField','CredentialField','ManagementField','ProxyHostField',
  'ProxyPortField','ProxyUserField','ProxyPasswordField');
var I,J,Pass:Integer; Bitmap:TBitmap; Png:TPortableNetworkGraphic;
  Field:TPanel;Scroll:NSScrollView;
begin
  { Exercise explicit app appearance independently of the macOS preference,
    including a dark/light round trip and all initially hidden notebook pages. }
  for Pass:=0 to 2 do begin
    SetMacApplicationAppearance(Pass mod 2);SetApplicationTheme(Pass mod 2);ApplyTheme(F);
    F.GuiResized(nil);ApplyMacTextFocusStyle(F);
    Check(F.RemoteField.Color=THEME_FIELD,'Remote ID palette must match OTP');
    Check(F.IdField.Color=THEME_FIELD,'Local ID palette must match OTP');
    Check(F.LocalPasswordField.Color=THEME_FIELD,'Local password palette must match OTP');
    for I:=-1 to 4 do begin
      F.HomePanel.Visible:=I<0;F.SettingsPanel.Visible:=I>=0;
      if I>=0 then F.SettingsPages.PageIndex:=I;
      if I<0 then F.ConnectButton.SetFocus else F.SettingsMenu.SetFocus;
      Application.Idle(False);Application.ProcessMessages;
      for J:=Low(Fields) to High(Fields) do begin
        Field:=F.FindComponent(Fields[J]) as TPanel;
        if not Field.IsVisible then Continue;
        Check(SameRenderedColor(NativePixel(NSView(Field.Handle),5,5),THEME_FIELD),
          Fields[J]+' theme background must survive the native bevel');
        Check(NativePixel(NSView(Field.Handle),0,Field.Height div 2)<>THEME_FIELD,
          Fields[J]+' must have a visible border without focus');
        CheckRoundedField(Field);
      end;
      if I>=0 then begin
        Scroll:=NSScrollView(F.SettingsMenu.Handle);
        Check(SameRenderedColor(NativePixel(Scroll,8,F.SettingsMenu.Height-8),THEME_SURFACE),
          'Sidebar empty area must match owner-drawn rows, pass '+IntToStr(Pass)+' actual '+IntToHex(NativePixel(Scroll,8,F.SettingsMenu.Height-8),6)+' expected '+IntToHex(THEME_SURFACE,6));
      end;
      if I=3 then CheckRelayMemoBorders(F);
      if Pass in [1,2] then begin
        Bitmap:=F.GetFormImage;Png:=TPortableNetworkGraphic.Create;
        try Png.Assign(Bitmap);Png.SaveToFile('artifacts/macos-arm64/theme-'+IntToStr(Pass)+'-page-'+IntToStr(I)+'.png');
        finally Png.Free;Bitmap.Free;end;
      end;
    end;
    F.SettingsPanel.Visible:=False;F.HomePanel.Visible:=True;
    F.RemoteCombo.SetFocus;
    NSComboBox(F.RemoteCombo.Handle).window.makeKeyAndOrderFront(nil);
    Application.Idle(False);Application.ProcessMessages;
    CheckRoundedField(F.RemoteField);
    Check(Blue(NativePixel(NSView(F.RemoteField.Handle),0,F.RemoteField.Height div 2))>
      Red(NativePixel(NSView(F.RemoteField.Handle),0,F.RemoteField.Height div 2)),
      'Focused rounded border must replace the resting stroke with blue');
    Bitmap:=F.GetFormImage;Png:=TPortableNetworkGraphic.Create;
    try Png.Assign(Bitmap);Png.SaveToFile('artifacts/macos-arm64/unified-field-focus-'+IntToStr(Pass)+'.png');
    finally Png.Free;Bitmap.Free;end;
    F.RemoteCombo.Enabled:=False;Application.Idle(False);Application.ProcessMessages;
    CheckRoundedField(F.RemoteField);
    Check(SameRenderedColor(NativePixel(NSView(F.RemoteField.Handle),0,F.RemoteField.Height div 2),THEME_FIELD_BORDER),
      'Disabled field must keep its resting outline without a blue focus');
    F.RemoteCombo.Enabled:=True;
    F.ConnectButton.SetFocus;Application.Idle(False);Application.ProcessMessages;
    CheckRoundedField(F.RemoteField);
    F.PasswordEntry:=TPasswordEntry.Create(F,False,nil,nil,nil,nil);
    F.ShowPasswordEntry;
    Application.Idle(False);Application.ProcessMessages;
    Check(NativePixel(NSView(F.PasswordPrompt.FPasswordField.Handle),5,5)=
      NativePixel(NSView(F.IdField.Handle),5,5),'OTP and MainForm must render the same theme background');
    CheckRoundedField(F.PasswordPrompt.FPasswordField);
    F.PasswordPrompt.Close;FreeAndNil(F.PasswordEntry);
    F.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,F.Width,F.Width*2);
    F.GuiResized(nil);ApplyMacTextFocusStyle(F);
    F.RemoteCombo.SetFocus;Application.Idle(False);Application.ProcessMessages;
    CheckRoundedField(F.RemoteField);CheckRoundedField(F.IdField);CheckRoundedField(F.LocalPasswordField);
    F.HomePanel.Visible:=False;F.SettingsPanel.Visible:=True;F.SettingsPages.PageIndex:=3;
    CheckRelayMemoBorders(F);
    F.SettingsPanel.Visible:=False;F.HomePanel.Visible:=True;
    F.AutoAdjustLayout(lapAutoAdjustForDPI,192,96,F.Width,F.Width div 2);
    F.GuiResized(nil);ApplyMacTextFocusStyle(F);
    Application.Idle(False);Application.ProcessMessages;CheckRoundedField(F.RemoteField);
  end;
  SetMacApplicationAppearance(1);SetApplicationTheme(1);ApplyTheme(F);
  F.GuiResized(nil);ApplyMacTextFocusStyle(F);
  F.RemoteCombo.SetFocus;
  WriteLn('PASS light/dark/light: shared rounded geometry, native field fill, focus/disabled outlines, OTP match, 96/192 DPI, all Settings pages');
end;
{ This test opens only the fixture's native combo. The cursor check briefly
  warps the pointer into that list, restores its position, and observes the
  real AppKit tracking loop rather than calling the adapter callbacks. }
type TPopupCheck=objcclass(NSObject)
  Combo:NSComboBox;
  Field:NSView;
  Ticks:Integer;
  CompletedCycles:Integer;
  CursorProbePending:Boolean;
  SavedPointer:NSPoint;
  SawVisiblePopup:Boolean;
  VisibleWidthWrong:Boolean;
  procedure observeWindow(Note:NSNotification);message 'observeWindow:';
  procedure restorePointer;message 'restorePointer';
  procedure openPopup;message 'openPopup';
  procedure tick(Timer:NSTimer);message 'tick:';
end;
var EarlyPopupProbe:TPopupCheck;
function PopupTable(V:NSView;Cell:NSCell):NSTableView;
var I:Integer;
begin
  Result:=nil;
  if V.isKindOfClass(NSTableView) and
    (NSObject(NSTableView(V).dataSource)=Cell) then Exit(NSTableView(V));
  for I:=0 to Integer(V.subviews.count)-1 do begin
    Result:=PopupTable(NSView(V.subviews.objectAtIndex(I)),Cell);
    if Assigned(Result) then Exit;
  end;
end;
procedure TPopupCheck.observeWindow(Note:NSNotification);
var W:NSWindow;Table:NSTableView;R:NSRect;
begin
  if not Assigned(Combo) or not Assigned(Field) or
    not Note.object_.isKindOfClass(NSWindow) then Exit;
  W:=NSWindow(Note.object_);
  if not W.isVisible or (W.styleMask<>NSBorderlessWindowMask) then Exit;
  Table:=PopupTable(W.contentView,Combo.cell);
  if not Assigned(Table) then Exit;
  SawVisiblePopup:=True;
  R:=Field.window.convertRectToScreen(Field.convertRect_toView(Field.bounds,nil));
  if (Abs(W.frame.origin.x-R.origin.x)>0.01) or
    (Abs(W.frame.size.width-R.size.width)>0.01) then VisibleWidthWrong:=True;
end;
procedure TPopupCheck.restorePointer;
begin
  if CursorProbePending then begin
    CGWarpMouseCursorPosition(CGPointMake(SavedPointer.x,
      CGDisplayBounds(CGMainDisplayID).size.height-SavedPointer.y));
    CursorProbePending:=False;
  end;
end;
procedure TPopupCheck.openPopup;
var P:NSPoint;Down,Up:NSEvent;Hit,Clip:NSView;R:NSRect;
  I,J:Integer;Table:NSTableView;Area:NSTrackingArea;
begin
  try
  Combo.selectText(nil);Combo.setNeedsDisplay;Combo.display;
  if Assigned(Combo.currentEditor) then begin
    Clip:=Combo.currentEditor.superview;
    R:=Combo.convertRect_fromView(Clip.frame,Clip.superview);
    if R.origin.x+R.size.width>Combo.bounds.size.width-10 then begin
      WriteLn('FAIL Native editor viewport covers the dropdown arrow');Flush(Output);Halt(1);end;
  end;
  P:=Combo.convertPoint_toView(NSMakePoint(Combo.bounds.size.width-10,Combo.bounds.size.height/2),NSView(Combo.window.contentView).superview);
  Hit:=NSView(Combo.window.contentView).hitTest(P);
  if Hit.isKindOfClass(NSTextView) then begin
    WriteLn('FAIL Native text editor intercepts the dropdown arrow');Flush(Output);Halt(1);end;
  P:=Combo.convertPoint_toView(NSMakePoint(Combo.bounds.size.width-10,Combo.bounds.size.height/2),nil);
  Down:=NSEvent.mouseEventWithType_location_modifierFlags_timestamp_windowNumber_context_eventNumber_clickCount_pressure(NSLeftMouseDown,P,0,0,Combo.window.windowNumber,nil,1,1,1);
  Up:=NSEvent.mouseEventWithType_location_modifierFlags_timestamp_windowNumber_context_eventNumber_clickCount_pressure(NSLeftMouseUp,P,0,0,Combo.window.windowNumber,nil,2,1,0);
  NSApp.postEvent_atStart(Up,True);
  Combo.window.sendEvent(Down);
  { Escape exits AppKit's nested popup event loop. Its dismissal notification
    must release our tracking area, including when the list is reused. }
  if CompletedCycles>0 then begin
    for I:=0 to Integer(NSApp.windows.count)-1 do begin
      Table:=PopupTable(NSWindow(NSApp.windows.objectAtIndex(I)).contentView,Combo.cell);
      if Assigned(Table) then
        for J:=0 to Integer(Table.enclosingScrollView.contentView.trackingAreas.count)-1 do begin
          Area:=NSTrackingArea(Table.enclosingScrollView.contentView.trackingAreas.objectAtIndex(J));
          Check(NSObject(Area.owner)<>NSObject(Combo.cell),
            'Dismissed popup must release its cursor tracking area');
        end;
    end;
    NSCursor.IBeamCursor.set_;
    NSObject(Combo.cell).performSelector_withObject(ObjCSelector('cursorUpdate:'),nil);
    Check(NSCursor.currentCursor=NSCursor.IBeamCursor,
      'Dismissed popup must not override the text editor cursor');
    Check(Assigned(Combo.currentEditor),'Popup dismissal must retain editable Remote ID');
    Check(Combo.currentEditor.isEditable,'Popup dismissal made Remote ID read-only');
    if CompletedCycles=2 then begin
      WriteLn('PASS native dropdown: two open/Escape cycles, editor still editable');
      Flush(Output);Halt(0);
    end;
    WriteLn('PASS native dropdown dismissal: tracking released, editor I-beam preserved');
    Flush(Output);
    Ticks:=1;
    performSelector_withObject_afterDelay(ObjCSelector('openPopup'),nil,0.2);
  end;
  except on E:Exception do begin
    WriteLn('FAIL popup dismissal: ',E.Message);Flush(Output);Halt(1);
  end;end;
end;
procedure TPopupCheck.tick(Timer:NSTimer);
var I:Integer;W:NSWindow;Table:NSTableView;Scroll:NSScrollView;
  Insets:NSEdgeInsets;R:NSRect;B:NSBitmapImageRep;Path:string;
  Area:NSTrackingArea;Owner:NSObject;Found:Boolean;Escape:NSEvent;P:NSPoint;Item:NSCell;
begin
  try
    Inc(Ticks);
    if Ticks=1 then begin
      Combo.window.makeKeyAndOrderFront(nil);
      performSelector_withObject_afterDelay(ObjCSelector('openPopup'),nil,0);
      Exit;
    end;
    if Ticks<3 then Exit;
    Table:=nil;W:=nil;
    for I:=0 to Integer(NSApp.windows.count)-1 do begin
      W:=NSWindow(NSApp.windows.objectAtIndex(I));
      if W.isVisible then Table:=PopupTable(W.contentView,Combo.cell);
      if Assigned(Table) then Break;
    end;
    if not Assigned(Table) and (Ticks<10) then Exit;
    Check(Assigned(Table),'Native popup did not open');
    Check(SawVisiblePopup and not VisibleWidthWrong,
      'Popup must match field width at its first visible window update, before correction observers');
    R:=Field.window.convertRectToScreen(Field.convertRect_toView(Field.bounds,nil));
    Check((Abs(W.frame.origin.x-R.origin.x)<0.01) and
      (Abs(W.frame.size.width-R.size.width)<0.01),
      'Dropdown left and right edges must match the visible Remote ID field');
    Check(Abs(Table.enclosingScrollView.frame.size.width-R.size.width)<0.01,
      'Native popup content must follow the new width');
    Item:=Table.preparedCellAtColumn_row(0,0);
    Check(Item.alignment=Combo.cell.alignment,'Dropdown must retain centred item text');
    Check(Abs(NSFont(Item.font).pointSize-NSFont(Combo.cell.font).pointSize)<0.01,
      'Dropdown must retain the original combo font size');
    Scroll:=Table.enclosingScrollView;Insets:=Scroll.contentInsets;
    Found:=False;
    for I:=0 to Integer(Scroll.contentView.trackingAreas.count)-1 do begin
      Area:=NSTrackingArea(Scroll.contentView.trackingAreas.objectAtIndex(I));
      Owner:=NSObject(Area.owner);
      if Assigned(Owner) and Owner.isKindOfClass(NSClassFromString(NSSTR('TPlainComboCell'))) then begin
        Check(not Found,'Popup cursor tracking must not accumulate on window updates');
        Found:=True;
        Check((Area.options and NSTrackingActiveInActiveApp)<>0,
          'Popup cursor must work even when the popup is not the key window');
        Check((Area.options and NSTrackingInVisibleRect)<>0,
          'Popup cursor tracking must follow scrolling and Retina layout');
      end;
    end;
    Check(Found,'Popup cursor tracking was not installed');
    if not CursorProbePending then begin
      SavedPointer:=NSEvent.mouseLocation;
      R:=Scroll.contentView.window.convertRectToScreen(
        Scroll.contentView.convertRect_toView(Scroll.contentView.bounds,nil));
      P:=NSMakePoint(R.origin.x+R.size.width/2,R.origin.y+R.size.height/2);
      CGWarpMouseCursorPosition(CGPointMake(P.x,
        CGDisplayBounds(CGMainDisplayID).size.height-P.y));
      NSCursor.IBeamCursor.set_;CursorProbePending:=True;
      Exit; { The adapter's real event-tracking timer must now clear I-beam. }
    end;
    Check(NSCursor.currentCursor=NSCursor.arrowCursor,
      'Real popup tracking loop must clear stale I-beam without direct callback invocation');
    restorePointer;
    WriteLn('PASS actual popup cursor: nested AppKit loop restored arrow');
    Check((Insets.top>=0) and (Insets.bottom>=0) and
      (Abs(Insets.top-Insets.bottom)<0.01),
      Format('Dropdown must distribute native spare height symmetrically: %.1f/%.1f, viewport %.1f',
        [Insets.top,Insets.bottom,Scroll.contentView.bounds.size.height]));
    R:=Table.convertRect_toView(Table.rectOfRow(0),Scroll.contentView);
    { A long list reopens at the previous scroll position. Verify its first
      margin on initial opening; reachability of the end is checked below. }
    if (CompletedCycles=0) and (ParamStr(1)<>'--dropdown-cursor') then
    Check(Abs(R.origin.y-Scroll.contentView.bounds.origin.y-Insets.top)<0.5,
      Format('First row must start after the top inset: row %.1f clip %.1f inset %.1f viewport %.1f popup y %.1f',
        [R.origin.y,Scroll.contentView.bounds.origin.y,Insets.top,Scroll.contentView.bounds.size.height,W.frame.origin.y]));
    if (Table.numberOfRows<=Combo.numberOfVisibleItems) and
      (ParamStr(1)<>'--dropdown-cursor') then begin
      R:=Table.convertRect_toView(Table.rectOfRow(Table.numberOfRows-1),Scroll.contentView);
      Check(Abs(Scroll.contentView.bounds.origin.y+Scroll.contentView.bounds.size.height-
        R.origin.y-R.size.height-Insets.bottom)<0.5,'Last row bottom margin');
    end else if Table.numberOfRows>Combo.numberOfVisibleItems then begin
      Table.scrollRowToVisible(Table.numberOfRows-1);
      R:=Table.rectOfRow(Table.numberOfRows-1);
      Check(R.origin.y+R.size.height<=Scroll.contentView.bounds.origin.y+
        Scroll.contentView.bounds.size.height+0.5,'Last remembered item must remain reachable');
    end;
    Path:='artifacts/macos-arm64/dropdown-'+ParamStr(2)+'-'+ParamStr(3)+'-'+ParamStr(4)+'.png';
    B:=W.contentView.bitmapImageRepForCachingDisplayInRect(W.contentView.bounds);
    W.contentView.cacheDisplayInRect_toBitmapImageRep(W.contentView.bounds,B);
    B.representationUsingType_properties(NSPNGFileType,nil).writeToFile_atomically(
      NSString.stringWithUTF8String(PChar(Path)),True);
    WriteLn('PASS native dropdown: items=',Table.numberOfRows,' theme=',ParamStr(3),
      ' DPI=',ParamStr(4),' width=',W.frame.size.width:0:1,
      ' top=',Insets.top:0:1,' bottom=',Insets.bottom:0:1);
    Inc(CompletedCycles);
    Escape:=NSEvent.keyEventWithType_location_modifierFlags_timestamp_windowNumber_context_characters_charactersIgnoringModifiers_isARepeat_keyCode(
      NSKeyDown,NSMakePoint(0,0),0,0,W.windowNumber,nil,NSSTR(#27),NSSTR(#27),False,53);
    NSApp.postEvent_atStart(Escape,True);
    Ticks:=-100; { Await the end of the nested popup loop before reopening. }
  except on E:Exception do begin restorePointer;WriteLn('FAIL ',E.Message);Flush(Output);Halt(1);end;end;
end;
procedure CheckPopup(F:TTestForm);
var Probe:TPopupCheck;Timer:NSTimer;I,Theme,DPI:Integer;R,Work:NSRect;Origin:NSPoint;
begin
  NSApp.finishLaunching;
  Theme:=StrToInt(ParamStr(3));DPI:=StrToInt(ParamStr(4));
  SetMacApplicationAppearance(Theme);SetApplicationTheme(Theme);ApplyTheme(F);
  F.RemoteCombo.Items.Clear;
  for I:=1 to StrToInt(ParamStr(2)) do F.RemoteCombo.Items.Add(Format('111 222 333 %.3d',[I]));
  if DPI<>96 then F.AutoAdjustLayout(lapAutoAdjustForDPI,96,DPI,F.Width,F.Width*DPI div 96);
  F.GuiResized(nil);ApplyMacTextFocusStyle(F);F.RemoteCombo.SetFocus;
  Probe:=EarlyPopupProbe;Probe.Combo:=NSComboBox(F.RemoteCombo.Handle);
  Probe.Field:=NSView(F.RemoteField.Handle);
  { At simulated 288 DPI the original full form exceeds this test monitor.
    Place the tested field inside the work area so AppKit does not clip the
    popup to the off-screen form's location. Production layout is unchanged. }
  if DPI=288 then begin
    R:=Probe.Field.window.convertRectToScreen(Probe.Field.convertRect_toView(Probe.Field.bounds,nil));
    Work:=Probe.Field.window.screen.visibleFrame;Origin:=Probe.Field.window.frame.origin;
    Origin.y:=Origin.y+Work.origin.y+Work.size.height/2-R.origin.y-R.size.height/2;
    Probe.Field.window.setFrameOrigin(Origin);
  end;
  Timer:=NSTimer.timerWithTimeInterval_target_selector_userInfo_repeats(0.3,Probe,ObjCSelector('tick:'),nil,True);
  NSRunLoop.currentRunLoop.addTimer_forMode(Timer,NSRunLoopCommonModes);
  NSRunLoop.currentRunLoop.addTimer_forMode(Timer,NSEventTrackingRunLoopMode);
  NSRunLoop.currentRunLoop.addTimer_forMode(Timer,NSModalPanelRunLoopMode);
  Application.Run;
end;
function ComboGlyphBounds(Combo:NSComboBox):NSRect;
var Image:NSBitmapImageRep;X,Y,L,T,R,B:Integer;Scale:Double;
begin
  Combo.setNeedsDisplay;Combo.display;
  Image:=Combo.bitmapImageRepForCachingDisplayInRect(Combo.bounds);
  Combo.cacheDisplayInRect_toBitmapImageRep(Combo.bounds,Image);
  Scale:=Image.pixelsWide/Combo.bounds.size.width;
  L:=Image.pixelsWide;T:=Image.pixelsHigh;R:=-1;B:=-1;
  { The control's background is transparent. Ignore its dropdown arrow. }
  for Y:=0 to Image.pixelsHigh-1 do
    for X:=0 to Round(Image.pixelsWide-24*Scale)-1 do
      if Image.colorAtX_y(X,Y).alphaComponent>0.05 then begin
        if X<L then L:=X;if X>R then R:=X;
        if Y<T then T:=Y;if Y>B then B:=Y;
      end;
  Check(R>=L,'Remote ID text must be visible');
  Result:=NSMakeRect(L/Scale,T/Scale,(R-L+1)/Scale,(B-T+1)/Scale);
end;
procedure CheckRemoteTextPosition(F:TTestForm);
const Values:array[0..3]of string=('','123456789012','555 666 777 888','192.0.2.10:45820');
var Combo:NSComboBox;Rest,Focused:NSRect;Theme,Dpi,I,Pass:Integer;LongAddress:string;
begin
  Combo:=NSComboBox(F.RemoteCombo.Handle);
  NSApp.activateIgnoringOtherApps(True);Combo.window.makeKeyAndOrderFront(nil);
  F.RemoteCombo.TextHint:='Remote ID or address';
  for Dpi:=0 to 1 do begin
    if Dpi=1 then F.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,F.Width,F.Width*2);
    for Theme:=0 to 1 do begin
      Combo.window.makeFirstResponder(nil);
      SetMacApplicationAppearance(Theme);SetApplicationTheme(Theme);ApplyTheme(F);
      F.GuiResized(nil);ApplyMacTextFocusStyle(F);Application.ProcessMessages;
      for I:=Low(Values) to High(Values) do begin
        Combo.window.makeFirstResponder(nil);Application.ProcessMessages;
        F.RemoteCombo.Items.Clear;F.RemoteCombo.Text:=Values[I];
        if I=2 then begin F.RemoteCombo.Items.Add(Values[I]);Combo.selectItemAtIndex(0);end;
        Rest:=ComboGlyphBounds(Combo);
        for Pass:=0 to 2 do begin
          F.RemoteCombo.SetFocus;Combo.selectText(nil);
          Check(Assigned(Combo.currentEditor),'Remote ID must keep native editing');
          Combo.currentEditor.setSelectedRange(NSMakeRange(Combo.currentEditor.string_.length,0));
          NSTextView(Combo.currentEditor).setInsertionPointColor(NSColor.clearColor);
          Application.ProcessMessages;
          NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.05));
          Focused:=ComboGlyphBounds(Combo);
          Check((Abs(Rest.origin.x-Focused.origin.x)<=1) and
            (Abs(Rest.origin.y-Focused.origin.y)<=1) and
            (Abs(Rest.size.width-Focused.size.width)<=1) and
            (Abs(Rest.size.height-Focused.size.height)<=1),
            Format('Remote ID glyphs moved on focus: DPI %d theme %d text %d pass %d; %.2f,%.2f vs %.2f,%.2f',
              [Dpi,Theme,I,Pass,Rest.origin.x,Rest.origin.y,Focused.origin.x,Focused.origin.y]));
          Combo.window.makeFirstResponder(nil);Application.ProcessMessages;
          Check(F.RemoteCombo.Text=Values[I],'Focus transition changed Remote ID');
          Focused:=ComboGlyphBounds(Combo);
          Check((Abs(Rest.origin.x-Focused.origin.x)<=1) and
            (Abs(Rest.origin.y-Focused.origin.y)<=1),'Remote ID shifted after blur');
        end;
      end;
      Combo.window.makeFirstResponder(nil);F.RemoteCombo.Text:='';
      F.RemoteCombo.SetFocus;Combo.selectText(nil);
      NSTextView(Combo.currentEditor).insertText(NSSTR('123456789012'));
      Combo.window.makeFirstResponder(nil);Application.ProcessMessages;
      Check(F.RemoteCombo.Text='123456789012','Typing into the native editor must remain functional');
      F.RemoteCombo.Text:='';F.RemoteCombo.SetFocus;Combo.selectText(nil);
      LongAddress:=StringOfChar('a',100)+'.example.net:45820';
      NSTextView(Combo.currentEditor).insertText(NSSTR(LongAddress));
      Combo.setNeedsDisplay;Combo.display;Application.ProcessMessages;
      Check(Combo.currentEditor.string_.isEqualToString(NSSTR(LongAddress)),
        'An address wider than the field must remain editable');
      Combo.window.makeFirstResponder(nil);Application.ProcessMessages;
      Check(F.RemoteCombo.Text=LongAddress,'Layout must not truncate a long address value');
    end;
  end;
  F.AutoAdjustLayout(lapAutoAdjustForDPI,192,96,F.Width,F.Width div 2);
  Combo.window.makeFirstResponder(nil);F.RemoteCombo.Items.Clear;F.RemoteCombo.Text:='';
  F.GuiResized(nil);ApplyMacTextFocusStyle(F);
  WriteLn('PASS Remote ID: rendered hint, typed ID, history and address keep glyph positions on focus/blur; light/dark, 96/192 DPI and repeated native edits');
end;

var F:TTestForm; Native:NSTextField; Editor:NSText; Combo:NSComboBox; R:NSRect; I,TitleFontHeight:Integer; Bitmap:TBitmap; Png:TPortableNetworkGraphic;
begin
  try
    Application.Initialize;
    NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular);
    if (ParamStr(1)='--dropdown') or (ParamStr(1)='--dropdown-cursor') then begin
      EarlyPopupProbe:=TPopupCheck.alloc.init;
      { Observe before the production cell registers its update fallback. }
      NSNotificationCenter.defaultCenter.addObserver_selector_name_object(
        EarlyPopupProbe,ObjCSelector('observeWindow:'),NSWindowDidUpdateNotification,nil);
    end;
    F:=TTestForm.Create(nil);
    try
      F.ElevationBanner.Visible:=False;F.HeaderArea.Height:=F.HeaderPanel.Height;
      F.Show; Application.ProcessMessages;
      if ParamStr(1)='--settings-icon' then begin
        CheckSettingsIconHover(F);
        F.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,F.Width,F.Width*2);
        F.GuiResized(nil);CheckSettingsIconHover(F);Halt(0);
      end;
      if ParamStr(1)='--combo-focus' then begin CheckRemoteTextPosition(F);Halt(0);end;
      if ParamStr(1)='--settings-scroll' then begin
        CheckSettingsScrolling(F);
        F.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,F.Width,F.Width*2);
        F.GuiResized(nil);CheckSettingsScrolling(F);Halt(0);
      end;
      CheckRemoteTextPosition(F);
      Check(not F.GrayscaleFontsCheck.Visible and not F.GrayscaleFontsLabel.Visible and
        not F.GrayscaleFontsNote.Visible,'Windows font smoothing setting must be hidden on Mac');
      F.RemoteCombo.Items.Add('111 222 333 444');
      F.RemoteCombo.Items.Add('555 666 777 888');
      if (ParamStr(1)='--dropdown') or (ParamStr(1)='--dropdown-cursor') then CheckPopup(F);
      Check(NSComboBox(F.RemoteCombo.Handle).numberOfItems=2,'Native dropdown datasource');
      NSComboBox(F.RemoteCombo.Handle).selectItemAtIndex(1);
      Check(F.RemoteCombo.Text='555 666 777 888','Native dropdown selection');
      Combo:=NSComboBox(F.RemoteCombo.Handle);
      F.RemoteCombo.SetFocus;Combo.selectText(nil);Application.ProcessMessages;
      NSApp.activateIgnoringOtherApps(True);Combo.window.makeKeyAndOrderFront(nil);
      NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.1));
      Application.Idle(False);Application.ProcessMessages;
      Check(Assigned(FocusBorder(F.RemoteField)) and not FocusBorder(F.RemoteField).isHidden,
        'Remote ID must show its thin focus border');
      Check(Assigned(Combo.currentEditor),'Selected history entry must keep its editor');
      { Reproduce AppKit's dropdown close: a stock title-height clip viewport
        around the larger single-line field editor. }
      R:=Combo.currentEditor.superview.frame;
      R.size.height:=Combo.cell.titleRectForBounds(Combo.bounds).size.height;
      Combo.currentEditor.superview.setFrame(R);
      Combo.setNeedsDisplay;Combo.display;Application.ProcessMessages;
      NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.1));
      Bitmap:=F.GetFormImage;Png:=TPortableNetworkGraphic.Create;try Png.Assign(Bitmap);Png.SaveToFile('artifacts/macos-arm64/combo-selection.png');finally Png.Free;Bitmap.Free;end;
      Check(Combo.currentEditor.superview.frame.size.height>=
        Combo.currentEditor.frame.size.height-0.5,'History selection must not clip the text');
      Check(F.RemoteCombo.Text='555 666 777 888','Layout correction must preserve selected history');
      F.RemoteCombo.Items.Clear;F.RemoteCombo.Text:='';
      Check(DisplayMacIdentity('012345678901')='012 345 678 901','Identity grouping');
      Check(Abs(F.LocalIdEdit.Top*2+F.LocalIdEdit.Height-F.IdField.ClientHeight)<=1,'ID vertical centering');
      Check(Abs(F.LocalPasswordEdit.Top*2+F.LocalPasswordEdit.Height-F.LocalPasswordField.ClientHeight)<=1,'Password vertical centering');
      Check((F.ClientWidth=SHELL_WIDTH) and (F.ClientHeight=SHELL_HEIGHT),'Windows shell dimensions at 96 DPI: '+IntToStr(F.ClientWidth)+'x'+IntToStr(F.ClientHeight)+' @'+IntToStr(F.PixelsPerInch));
      Check((F.HeaderPanel.Height=HEADER_HEIGHT) and (F.StatusPanel.Height=STATUS_HEIGHT),'Windows header/status dimensions');
      Check((F.ConnectButton.Width=298) and (F.ConnectButton.Height=SHELL_ENTRY_HEIGHT),'Windows Connect dimensions');
      Check((F.RemoteField.Width=F.IdField.Width) and (F.RemoteField.Height=F.IdField.Height),'Remote field visible bounds');
      F.ConnectButton.OnClick:=@F.ObserveClick;
      NSButton(F.ConnectButton.Handle).performClick(nil);
      Check(F.Clicks=1,'Native Connect action was lost while styling');
      Check(Round(NSView(F.ConnectButton.Handle).frame.size.height)=40,'Connect native height');
      Check(NSButton(F.ConnectButton.Handle).bezelStyle=NSRegularSquareBezelStyle,'Connect must support the full designed height');
      Check(not NSComboBox(F.RemoteCombo.Handle).isBordered and not NSComboBox(F.RemoteCombo.Handle).isBezeled,'Remote ID uses the full-height LFM container');
      Check(NSView(F.RemoteCombo.Handle).focusRingType=NSFocusRingTypeNone,'Remote ID focus ring');
      Check(NSView(F.CredentialEdit.Handle).focusRingType=NSFocusRingTypeNone,'Credential focus ring');
      Check(NSView(F.ProxyPassword.Handle).focusRingType=NSFocusRingTypeNone,'Proxy password focus ring');
      Check(Abs(F.RemoteCombo.Top*2+F.RemoteCombo.Height-F.RemoteField.ClientHeight)<=1,'Remote ID editor vertical centering');
      Check((F.RemoteField.Width=298) and (F.RemoteField.Height=SHELL_ENTRY_HEIGHT),'Windows remote entry dimensions');
      CheckSettingsButtons(F,1);
      CheckProxyEditors(F);
      CheckThemeRendering(F);
      TitleFontHeight:=F.ReceiveTitle.Font.Height;
      F.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,F.Width,F.Width*2);
      Application.ProcessMessages;
      Check(F.ClientWidth=SHELL_WIDTH*2,'Shell logical DPI scaling');
      CheckSettingsButtons(F,2);
      F.AutoAdjustLayout(lapAutoAdjustForDPI,192,96,F.Width,F.Width div 2);
      Application.ProcessMessages;
      Check(F.ClientWidth=SHELL_WIDTH,'Shell DPI round trip');
      CheckSettingsButtons(F,1);
      Check((F.ConnectButton.Width=298) and (F.ConnectButton.Height=40),'Control DPI round trip '+IntToStr(F.ConnectButton.Width)+'x'+IntToStr(F.ConnectButton.Height));
      Check(F.ReceiveTitle.Font.Height=TitleFontHeight,'Title font DPI round trip '+IntToStr(F.ReceiveTitle.Font.Height));
      Check(not Assigned(F.PasswordPrompt),'Password dialog must not open at startup');
      Check(F.HomePanel.Visible and not F.SettingsPanel.Visible,'Original Home page');
      Check(F.RemoteCombo.TextHint='Remote ID or address','Original Remote ID hint');
      Check(F.CopyDetailsLabel.Caption='Copy ID and password','Original copy label');
      Check(F.SettingsMenu.Items.Count=5,'All original settings pages');
      Check(F.FindComponent('StopButton')=nil,'No added disconnect button');
      Check(F.FindComponent('ListenButton')=nil,'No added diagnostic listener');
      Check(F.FindComponent('Availability')=nil,'No added platform explanation');
      Check(F.FindComponent('SessionLabel')=nil,'No duplicate status line');
      Check(F.FindComponent('RemoteIdLabel')=nil,'No added remote label');
      F.PasswordEntry:=TPasswordEntry.Create(F,False,nil,nil,nil,nil);
      F.ShowPasswordEntry;
      Check(F.HomePanel.Visible and not F.SettingsPanel.Visible,'Password must return to home');
      Check(Assigned(F.PasswordPrompt) and F.PasswordPrompt.Visible,'Separate password dialog');
      Check((F.PasswordPrompt.ClientWidth=460) and (F.PasswordPrompt.ClientHeight=250),'Windows password dialog dimensions');
      Check((F.PasswordPrompt.FPasswordField.Width=298) and (F.PasswordPrompt.FPasswordField.Height=40),'Windows password field dimensions');
      Check((F.PasswordPrompt.FCancelButton.Width=130) and
        (F.PasswordPrompt.FCancelButton.Height=34) and
        (F.PasswordPrompt.FConfirmButton.Width=130) and
        (F.PasswordPrompt.FConfirmButton.Height=34),'Password buttons must match Windows logical dimensions');
      Check((Round(NSView(F.PasswordPrompt.FCancelButton.Handle).frame.size.width)=130) and
        (Round(NSView(F.PasswordPrompt.FCancelButton.Handle).frame.size.height)=34) and
        (Round(NSView(F.PasswordPrompt.FConfirmButton.Handle).frame.size.width)=130) and
        (Round(NSView(F.PasswordPrompt.FConfirmButton.Handle).frame.size.height)=34),
        'Native Cocoa buttons must use full designed bounds');
      Check(F.PasswordPrompt.FCancelButton.Left>=F.PasswordPrompt.FPasswordField.Left,
        'Cancel must stay inside the password field left margin');
      Check(F.PasswordPrompt.FConfirmButton.Left+F.PasswordPrompt.FConfirmButton.Width=
        F.PasswordPrompt.FPasswordField.Left+F.PasswordPrompt.FPasswordField.Width,
        'Connect must align with the password field right margin');
      Check(NSView(F.PasswordPrompt.FPasswordEdit.Handle).focusRingType=NSFocusRingTypeNone,
        'Password field focus ring');
      Check(F.PasswordPrompt.FPasswordEdit.PasswordChar<>#0,'Password must remain masked');
      Check(not F.PasswordPrompt.FConfirmButton.Enabled,'Empty password must not be submitted');
      { Inspect the first editor before any focus round trip, which otherwise
        hides the opaque secure-field clip background regression. }
      Editor:=NSTextField(F.PasswordPrompt.FPasswordEdit.Handle).currentEditor;
      Check(Assigned(Editor),'Missing initial password editor');
      Check(Assigned(Editor.superview) and Editor.superview.isKindOfClass(NSClipView),
        'Missing initial password clip view');
      Check(not NSClipView(Editor.superview).drawsBackground,
        'Initial password editor must be transparent like the token field');
      for I:=1 to 3 do begin
        F.RemoteCombo.Enabled:=True;
        F.RemoteCombo.SetFocus;
        F.PasswordPrompt.FPasswordEdit.Enabled:=True;
        F.PasswordPrompt.FPasswordEdit.SetFocus;
        F.RemoteCombo.Enabled:=False;
        Application.ProcessMessages;
        Native:=NSTextField(F.PasswordPrompt.FPasswordEdit.Handle);
        Check(Native.isKindOfClass(NSSecureTextField),'Expected native secure field');
        Check(Native.isEnabled and Native.isEditable,'Native password field is not editable');
        Editor:=Native.currentEditor;
        Check(Assigned(Editor),'Password did not acquire its native editor');
        Check(Editor.isEditable,'Native password editor is read-only');
        Check(not NSClipView(Editor.superview).drawsBackground,
          'Password editor background returned after refocus');
        F.PasswordPrompt.FPasswordEdit.Enabled:=False;
        Application.ProcessMessages;
      end;
      F.PasswordPrompt.FPasswordEdit.Enabled:=True;
      F.PasswordPrompt.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,460,920);
      Check(F.PasswordPrompt.ClientWidth=920,'Password dialog DPI scaling');
      Check((F.PasswordPrompt.FCancelButton.Width=260) and
        (F.PasswordPrompt.FConfirmButton.Height=68),'Password buttons high DPI scaling');
      Check(F.PasswordPrompt.FCancelButton.Left>=F.PasswordPrompt.FPasswordField.Left,
        'High DPI Cancel must stay inside the password field left margin');
      Check(F.PasswordPrompt.FConfirmButton.Left+F.PasswordPrompt.FConfirmButton.Width=
        F.PasswordPrompt.FPasswordField.Left+F.PasswordPrompt.FPasswordField.Width,
        'High DPI Connect must align with the password field right margin');
      F.PasswordPrompt.AutoAdjustLayout(lapAutoAdjustForDPI,192,96,920,460);
      Check(F.PasswordPrompt.ClientWidth=460,'Password dialog DPI round trip');
      F.PasswordPrompt.FPasswordEdit.SetFocus;
      NSApp.activateIgnoringOtherApps(True);
      NSTextField(F.PasswordPrompt.FPasswordEdit.Handle).window.makeKeyAndOrderFront(nil);
      NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.1));
      Application.Idle(False);
      Application.ProcessMessages;
      Check(Assigned(NSTextField(F.PasswordPrompt.FPasswordEdit.Handle).currentEditor),
        'Password focus lost after DPI adjustment');
      Check(Assigned(FocusBorder(F.PasswordPrompt.FPasswordField)), 'Missing native focus decoration');
      Check(not FocusBorder(F.PasswordPrompt.FPasswordField).isHidden,'Focused password border is hidden');
      Check(FocusBorder(F.PasswordPrompt.FPasswordField).hitTest(NSMakePoint(10,10))=nil,
        'Focus decoration must not intercept editing clicks');
      F.PasswordPrompt.FCancelButton.SetFocus;Application.Idle(False);Application.ProcessMessages;
      Check(not FocusBorder(F.PasswordPrompt.FPasswordField).isHidden,'Resting password border must remain visible');
      Check(SameRenderedColor(NativePixel(NSView(F.PasswordPrompt.FPasswordField.Handle),0,
        F.PasswordPrompt.FPasswordField.Height div 2),THEME_FIELD_BORDER),
        'Password border must return to the resting theme color after focus leaves');
      F.PasswordPrompt.FPasswordEdit.SetFocus;Application.Idle(False);Application.ProcessMessages;
      Bitmap:=F.PasswordPrompt.GetFormImage;Png:=TPortableNetworkGraphic.Create;
      try Png.Assign(Bitmap);Png.SaveToFile('artifacts/macos-arm64/password-dialog.png');
      finally Png.Free;Bitmap.Free;end;
      Check(Abs(F.PasswordPrompt.FPasswordEdit.Top*2+F.PasswordPrompt.FPasswordEdit.Height-F.PasswordPrompt.FPasswordField.ClientHeight)<=1,'Dialog password vertical centering');
      F.PasswordPrompt.FPasswordEdit.Text:='123';
      Check(not F.PasswordPrompt.FConfirmButton.Enabled,'Incomplete password must not enable Connect');
      F.PasswordPrompt.FPasswordEdit.Text:='!!!!!!!!';
      Check(not F.PasswordPrompt.FConfirmButton.Enabled,'Invalid alphabet must not enable Connect');
      F.PasswordPrompt.FPasswordEdit.Text:='abc23456';
      Check(F.PasswordPrompt.FConfirmButton.Enabled,'Valid password must enable Connect');
      NSButton(F.PasswordPrompt.FConfirmButton.Handle).performClick(nil);
      Application.ProcessMessages;
      Check(F.PasswordPrompt.ModalResult=mrOK,'Native Connect must preserve accepted password result');
      Check(F.PasswordPrompt.Password='abc23456','Accepted password lost before submission');
      F.PasswordPrompt.ModalResult:=mrNone;
      NSButton(F.PasswordPrompt.FCancelButton.Handle).performClick(nil);
      Check(F.PasswordPrompt.ModalResult=mrCancel,'Cancel must cancel the attempt');
      F.PasswordPrompt.ModalResult:=mrNone;
      F.PasswordPrompt.Close;
      Check((F.PasswordPrompt.ModalResult=mrCancel) and (F.PasswordPrompt.Password=''),'Closing must cancel and clear secret');
      FreeAndNil(F.PasswordEntry.Prompt);
      Application.ProcessMessages;
      R:=TCocoaWSCustomForm.GetWindowFromHandle(F).frame;
      F.RemoteCombo.Enabled:=True;
      for I:=1 to 3 do begin
        Application.QueueAsyncCall(@F.MinimizeAfterFocus,0);
        Application.ProcessMessages;
        NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(1.0));
        Check(TCocoaWSCustomForm.GetWindowFromHandle(F).isMiniaturized,
          'Receiver session must actually minimize the Cocoa window');
        Check(F.WindowState=wsMinimized,'Native and LCL minimized state must agree');
        RestoreMinimizedForm(F,F.RemoteCombo);Application.ProcessMessages;
        NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.5));
        { A fixed-size Cocoa window reports isZoomed even at its designed size. }
        Check(F.WindowState<>wsMinimized,'Session teardown must restore minimized MainForm');
        Check(not TCocoaWSCustomForm.GetWindowFromHandle(F).isMiniaturized,
          'Restored MainForm must leave the Dock');
        Application.ProcessMessages;
        Check(F.ActiveControl=F.RemoteCombo,'Session restore must focus Remote ID');
        Check(Assigned(NSComboBox(F.RemoteCombo.Handle).currentEditor),
          'Native restored first responder must be Remote ID editor');
        Check((Abs(TCocoaWSCustomForm.GetWindowFromHandle(F).frame.size.width-R.size.width)<1) and
          (Abs(TCocoaWSCustomForm.GetWindowFromHandle(F).frame.size.height-R.size.height)<1),
          'Dock round trip must preserve the designed window size');
      end;
      F.WindowState:=wsMaximized;Application.ProcessMessages;
      RestoreMinimizedForm(F);
      Check(F.WindowState=wsMaximized,'Restore must preserve a non-minimized window');
      F.WindowState:=wsNormal;
      CheckDiagnosticSettings(F);
      WriteLn('PASS: three native Cocoa minimize/restore cycles, LCL state synchronization, non-minimized state preserved');
      WriteLn('PASS: original shared MainForm resource and controls, password dialog confirm/cancel/close, DPI and native secure password focus');
    finally F.Free; end;
  except on E:Exception do begin WriteLn(StdErr,E.Message); DumpExceptionBackTrace(StdErr); Halt(1); end; end;
end.
