program LinuxMainFormTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,Controls,Graphics,SysUtils,Types,StdCtrls,ExtCtrls,MainForm,qt5,qtwidgets,qtobjects,GuiLayout,LetsAssistTheme,LetsAssistLogPaths,
 LetsAssistSettingsStore,LetsAssistListeningPort,LinuxControlStyle;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
procedure CheckOutlinePixels;
var Shot:TBitmap;Painter:QPainterH;Scale:Double;Mode,I,J,L,T,R,B,Thickness:Integer;Background:TColor;
begin
 Shot:=TBitmap.Create;
 try
  Shot.SetSize(400,200);
  for Mode:=0 to 1 do for I:=0 to 2 do for J:=0 to 3 do begin
   if Mode=0 then Background:=$DEDEDE else Background:=$2A2522;
   Scale:=1+I*0.25;
   Shot.Canvas.Brush.Color:=Background;Shot.Canvas.FillRect(0,0,400,200);
   Painter:=TQtDeviceContext(Shot.Canvas.Handle).Widget;
   QPainter_save(Painter);
   QPainter_scale(Painter,Scale,Scale);QPainter_translate(Painter,0.25*J,0.25*J);
   PaintLinuxMenuOutline(Shot.Canvas,Rect(20,20,220,80),1,3,$BD731F);
   QPainter_restore(Painter);
   L:=Round((20+0.25*J)*Scale);T:=L;
   R:=Round((220+0.25*J)*Scale);B:=Round((80+0.25*J)*Scale);
   Thickness:=Round(Scale);
   Check(ColorToRGB(Shot.Canvas.Pixels[(L+R) div 2,T])=$BD731F,'Top outline is partially covered');
   Check(ColorToRGB(Shot.Canvas.Pixels[(L+R) div 2,B-1])=$BD731F,'Bottom outline is partially covered');
   Check(ColorToRGB(Shot.Canvas.Pixels[L,(T+B) div 2])=$BD731F,'Left outline is partially covered');
   Check(ColorToRGB(Shot.Canvas.Pixels[R-1,(T+B) div 2])=$BD731F,'Right outline is partially covered');
   Check(ColorToRGB(Shot.Canvas.Pixels[(L+R) div 2,T+Thickness])=ColorToRGB(Background),'Top outline thickness changed');
   Check(ColorToRGB(Shot.Canvas.Pixels[(L+R) div 2,B-1-Thickness])=ColorToRGB(Background),'Bottom outline thickness changed');
   Check(ColorToRGB(Shot.Canvas.Pixels[L+Thickness,(T+B) div 2])=ColorToRGB(Background),'Left outline thickness changed');
   Check(ColorToRGB(Shot.Canvas.Pixels[R-1-Thickness,(T+B) div 2])=ColorToRGB(Background),'Right outline thickness changed');
  end;
 finally Shot.Free;end;
end;
procedure CheckRoundedButtons;
var Host:TForm;Button:TButton;Shot:TBitmap;EnabledState:Boolean;
begin
 Host:=TForm.CreateNew(nil);
 try
  Host.Color:=$193A57;Host.ClientWidth:=220;Host.ClientHeight:=100;
  Button:=TButton.Create(Host);Button.Parent:=Host;Button.SetBounds(20,20,180,50);
  Button.Color:=clBlue;Button.Caption:='Test';StyleLinuxButton(Button);
  Host.Show;Application.ProcessMessages;
  for EnabledState:=False to True do begin
   Button.Enabled:=EnabledState;Button.Repaint;Application.ProcessMessages;
   Shot:=Host.GetFormImage;
   try
    Check(ColorToRGB(Shot.Canvas.Pixels[20,20])=ColorToRGB(Host.Color),
      'Button corner is rectangular, enabled='+BoolToStr(EnabledState,True));
    Check(ColorToRGB(Shot.Canvas.Pixels[30,45])<>ColorToRGB(Host.Color),
      'Button fill disappeared');
   finally Shot.Free;end;
  end;
 finally Host.Free;end;
end;
procedure CheckMenuTheme(Form:TLetsAssistMainForm);
var Mode:Integer;Shot:TBitmap;P:TPoint;
begin
 for Mode:=0 to 1 do begin
  SetApplicationTheme(Mode);ApplyTheme(Form);Application.ProcessMessages;
  P:=Form.ScreenToClient(Form.SettingsMenu.ClientToScreen(Point(20,Form.SettingsMenu.ClientHeight-10)));
  Shot:=Form.GetFormImage;
  try
   Check(ColorToRGB(Shot.Canvas.Pixels[P.X,P.Y])=ColorToRGB(Form.SettingsMenu.Color),
     'Empty Settings menu viewport retained the previous theme');
  finally Shot.Free;end;
 end;
end;
var Form:TLetsAssistMainForm;Deadline:QWord;Bitmap:TBitmap;PNG:TPortableNetworkGraphic;I:Integer;Entry:TEdit;Host:TPanel;Editor:QLineEditH;Label_:TLabel;View:QAbstractItemViewH;Value:QVariantH;Font:QFontH;R:TRect;Pix:QPixmapH;FileName,N:WideString;Children:TPtrIntArray;Found:Integer;
begin
 try
 Application.Initialize;CheckOutlinePixels;CheckRoundedButtons;DesktopPublicReceiverTestDisabled:=True;DesktopInputTestDisabled:=True;
 EnableUnifiedSettings(LetsAssistDataDirectory);
 SaveListeningPort(LetsAssistDataDirectory+'listening-port.txt',45995);
 Application.CreateForm(TLetsAssistMainForm,Form);
 try
  Check(not Application.Icon.Empty,'Application icon was not loaded');
  Form.Show;Deadline:=GetTickCount64+5000;
  repeat Application.ProcessMessages;Sleep(10);
  until Form.LocalPasswordEdit.Enabled or (GetTickCount64>=Deadline);
  Check(Form.LocalPasswordEdit.Enabled and (Form.LocalPasswordEdit.Text<>''),
    'Real receiver did not listen: '+Form.StatusLabel.Caption);
  Check(Form.LocalIdEdit.Text<>'','Persistent public identity was not loaded');
  Check(Form.ProxyType.Height=Form.ListeningPortField.Height,'Proxy choice field differs from designed text field height');
  Check(Form.ComboMonitor.Height=Round(Form.ListeningPortField.Height*36/40),'Monitor choice field differs from shared design height');
  Check(Form.SettingsMenu.Items.Count=5,'Permissions is still exposed outside macOS');
  Check(not Form.PermissionsTab.Visible,'Permissions page remained visible');
  for I:=0 to 6 do begin
    case I of
      0:Entry:=Form.CredentialEdit;1:Entry:=Form.ManagementEdit;2:Entry:=Form.ListeningPortEdit;
      3:Entry:=Form.ProxyHost;4:Entry:=Form.ProxyPort;5:Entry:=Form.ProxyUser;else Entry:=Form.ProxyPassword;
    end;
    case I of
      0:Label_:=Form.MethodDescription;1:Label_:=Form.ManagementLabel;2:Label_:=Form.PortLabel;
      3:Label_:=Form.ProxyHostLabel;4:Label_:=Form.ProxyPortLabel;5:Label_:=Form.ProxyUserLabel;else Label_:=Form.ProxyPasswordLabel;
    end;
    Host:=TPanel(Entry.Parent);
    Check(Host.Left=Label_.Left,Entry.Name+' is not aligned with the label above it');
    Check((Entry.Left=0) and (Entry.Width=Host.ClientWidth),Entry.Name+' has an extra field inset');
    Check(Entry.Height=Host.ClientHeight,Format('%s height %d does not fill designed height %d',[Entry.Name,Entry.Height,Host.ClientHeight]));
  end;
  Editor:=QComboBox_lineEdit(QComboBoxH(TQtWidget(Form.RemoteCombo.Handle).Widget));
  Check((QFont_pixelSize(QWidget_font(QWidgetH(Editor)))=QFont_pixelSize(QWidget_font(TQtWidget(Form.LocalIdEdit.Handle).Widget))) and
    (QFont_pointSizeF(QWidget_font(QWidgetH(Editor)))=QFont_pointSizeF(QWidget_font(TQtWidget(Form.LocalIdEdit.Handle).Widget))),
    'Remote ID native editor uses a smaller font');
  Check(Form.RemoteCombo.Height=Form.LocalPasswordEdit.Height,'Remote ID and password fields have different heights');
  Check((QLineEdit_alignment(QComboBox_lineEdit(QComboBoxH(TQtWidget(Form.RemoteCombo.Handle).Widget))) and QtAlignHCenter)<>0,'Remote ID text is not centered');
  MinimizeForm(Form);Application.ProcessMessages;
  RestoreMinimizedForm(Form,Form.RemoteCombo);
  Deadline:=GetTickCount64+500;
  repeat Application.ProcessMessages;Sleep(10);until GetTickCount64>=Deadline;
  Check(Form.WindowState<>wsMinimized,'Main window stayed minimized');
  Check((QWidget_windowState(TQtWidget(Form.Handle).Widget) and QtWindowMinimized)=0,'Native Qt window stayed minimized');
  { KWin can retain minimization while LCL/Qt report normal. A session-end
    restore must remap even when the reported minimized flags are absent. }
  Form.WindowState:=wsNormal;Form.Hide;
  RestoreMinimizedForm(Form,Form.RemoteCombo,True);Application.ProcessMessages;
  Check(Form.Visible and QWidget_isVisible(TQtWidget(Form.Handle).Widget),
    'Forced session-end restore skipped remapping a normal-state window');
  Check(not Form.ElevationBanner.Visible,'Windows elevation banner remained visible');
  Check(not Form.SectionAdministrator.Visible,'Windows administrator setting remained visible');
  Form.ProjectRelaysMemo.HandleNeeded;Form.CustomRelaysMemo.HandleNeeded;Form.GuiResized(nil);
  Check((QFrame_frameShape(QFrameH(TQtWidget(Form.ProjectRelaysMemo.Handle).Widget))<>QFrameNoFrame) and
    (QFrame_frameWidth(QFrameH(TQtWidget(Form.ProjectRelaysMemo.Handle).Widget))>0),'Project relay memo has no native border');
  Check((QFrame_frameShape(QFrameH(TQtWidget(Form.CustomRelaysMemo.Handle).Widget))<>QFrameNoFrame) and
    (QFrame_frameWidth(QFrameH(TQtWidget(Form.CustomRelaysMemo.Handle).Widget))>0),'Custom relay memo has no native border');
  Form.SettingsButtonClick(Form.SettingsButton);Application.ProcessMessages;
  Check(Form.SettingsPanel.Visible,'Original settings page failed to open');
  CheckMenuTheme(Form);
  if ParamStr(1)<>'' then begin
   { Do not activate credential-loading page handlers in a rendering fixture. }
   Form.SettingsMenu.OnClick:=nil;
   Form.SettingsMenu.ItemIndex:=1;Form.SettingsPages.PageIndex:=1;Form.GuiResized(nil);Application.ProcessMessages;
   Bitmap:=Form.GetFormImage;PNG:=TPortableNetworkGraphic.Create;
   try PNG.Assign(Bitmap);PNG.SaveToFile(ExtractFilePath(ParamStr(1))+'settings-network-fields.png');finally PNG.Free;Bitmap.Free;end;
   Form.SettingsMenu.ItemIndex:=2;Form.SettingsPages.PageIndex:=2;Form.GuiResized(nil);Application.ProcessMessages;
   Bitmap:=Form.GetFormImage;PNG:=TPortableNetworkGraphic.Create;
   try PNG.Assign(Bitmap);PNG.SaveToFile(ExtractFilePath(ParamStr(1))+'settings-proxy-fields.png');finally PNG.Free;Bitmap.Free;end;
   Form.SettingsMenu.ItemIndex:=3;Form.SettingsPages.PageIndex:=3;Form.GuiResized(nil);Application.ProcessMessages;
   Bitmap:=Form.GetFormImage;PNG:=TPortableNetworkGraphic.Create;
   try PNG.Assign(Bitmap);PNG.SaveToFile(ExtractFilePath(ParamStr(1))+'settings-relays-fields.png');finally PNG.Free;Bitmap.Free;end;
   RecreateWnd(Form.ProjectRelaysMemo);Application.ProcessMessages;Form.GuiResized(nil);Application.ProcessMessages;
   Found:=0;QObject_children(QObjectH(TQtWidget(Form.ProjectRelaysMemo.Handle).Widget),@Children);
   for I:=0 to High(Children) do begin
     QObject_objectName(QObjectH(Children[I]),@N);
     if N='letsassistMemoOutline' then begin
       Inc(Found);
       Check(QWidget_testAttribute(QWidgetH(Children[I]),QtWA_TransparentForMouseEvents),'Memo outline intercepts mouse input');
       Check(QWidget_focusPolicy(QWidgetH(Children[I]))=QtNoFocus,'Memo outline takes keyboard focus');
     end;
   end;
   Check(Found=1,'Memo outline was lost or duplicated after native handle recreation');
   QWidget_rect(TQtWidget(Form.ProjectRelaysMemo.Handle).Widget,@R);Pix:=QPixmap_Create();
   try
     QWidget_grab(TQtWidget(Form.ProjectRelaysMemo.Handle).Widget,Pix,@R);
     FileName:=UTF8Decode(ExtractFilePath(ParamStr(1))+'project-relays-native.png');QPixmap_save(Pix,@FileName);
   finally QPixmap_Destroy(Pix);end;
   PNG:=TPortableNetworkGraphic.Create;
   try
     PNG.LoadFromFile(UTF8Encode(FileName));
     Check(ColorToRGB(PNG.Canvas.Pixels[10,0])=ColorToRGB(THEME_FIELD_BORDER),'Native memo outline was configured but not painted');
   finally PNG.Free;end;
   QApplication_setActiveWindow(TQtWidget(Form.Handle).Widget);
   QWidget_setFocus(TQtWidget(Form.ProjectRelaysMemo.Handle).Widget);
   Deadline:=GetTickCount64+150;repeat Application.ProcessMessages;Sleep(10);until GetTickCount64>=Deadline;
   Pix:=QPixmap_Create();
   try
     QWidget_grab(TQtWidget(Form.ProjectRelaysMemo.Handle).Widget,Pix,@R);
     FileName:=UTF8Decode(ExtractFilePath(ParamStr(1))+'project-relays-focused.png');QPixmap_save(Pix,@FileName);
   finally QPixmap_Destroy(Pix);end;
   PNG:=TPortableNetworkGraphic.Create;
   try
     PNG.LoadFromFile(UTF8Encode(FileName));
     Check(ColorToRGB(PNG.Canvas.Pixels[10,0])=$F6B564,'Focused memo outline is not light blue');
   finally PNG.Free;end;
  end;
  Form.SettingsButtonClick(Form.SettingsButton);Application.ProcessMessages;
  Form.RemoteCombo.Items.Add('111111111111');Form.RemoteCombo.Items.Add('222222222222');
  Check(Assigned(Form.RemoteCombo.OnDropDown),'Remote ID popup style hook missing');
  Form.RemoteCombo.DroppedDown:=True;Application.ProcessMessages;
  View:=QComboBox_view(QComboBoxH(TQtWidget(Form.RemoteCombo.Handle).Widget));
  Check(QFont_pixelSize(QWidget_font(QWidgetH(View)))=QFont_pixelSize(QWidget_font(QWidgetH(Editor))),'Popup font differs from remote ID editor');
  Value:=QVariant_Create();Font:=QFont_Create();
  try
    for I:=0 to Form.RemoteCombo.Items.Count-1 do begin
      QComboBox_itemData(QComboBoxH(TQtWidget(Form.RemoteCombo.Handle).Widget),Value,I,QtTextAlignmentRole);
      Check((QVariant_toUInt(Value) and QtAlignHCenter)<>0,'Remote ID popup item is not centered');
      QListWidgetItem_font(QListWidget_item(QListWidgetH(View),I),Font);
      Check(QFont_pixelSize(Font)=QFont_pixelSize(QWidget_font(QWidgetH(Editor))),'Popup row font is smaller than editor font');
    end;
    if ParamStr(1)<>'' then begin
      QWidget_rect(QWidgetH(View),@R);Pix:=QPixmap_Create();
      try
        QWidget_grab(QWidgetH(View),Pix,@R);FileName:=UTF8Decode(ExtractFilePath(ParamStr(1))+'remote-id-popup.png');
        Check(QPixmap_save(Pix,@FileName),'Cannot save synthetic popup fixture');
      finally QPixmap_Destroy(Pix);end;
    end;
  finally QFont_Destroy(Font);QVariant_Destroy(Value);end;
  Form.RemoteCombo.DroppedDown:=False;Application.ProcessMessages;
  if ParamStr(1)<>'' then begin
   Form.LocalIdEdit.Text:='123456789012';Form.LocalPasswordEdit.Text:='sample';
   Form.RemoteCombo.SetFocus;
   QApplication_setActiveWindow(TQtWidget(Form.Handle).Widget);
   QWidget_setFocus(TQtWidget(Form.RemoteCombo.Handle).Widget);
   Application.ProcessMessages;Bitmap:=Form.GetFormImage;PNG:=TPortableNetworkGraphic.Create;
   try PNG.Assign(Bitmap);PNG.SaveToFile(ParamStr(1));finally PNG.Free;Bitmap.Free;end;
  end;
  WriteLn('PASS original main form: real identity, QUIC listener/password, platform controls, settings navigation and destruction');
 finally Form.Free;end;
 except on E:Exception do begin WriteLn(StdErr,'FAIL main form: ',E.Message);Halt(1);end;end;
end.
