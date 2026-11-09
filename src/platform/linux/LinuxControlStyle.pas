unit LinuxControlStyle;
{$mode objfpc}{$H+}
interface
uses Classes,StdCtrls,Controls,Graphics,ExtCtrls,Types;
procedure StyleLinuxWindowPalette(Background,Surface,Text,Border:TColor);
procedure PaintLinuxMenuOutline(Canvas:TCanvas;const Bounds:TRect;Stroke,Radius:Integer;Color:TColor);
procedure StyleLinuxTextFields(Background,Text,Border:TColor);
procedure CenterLinuxCombo(Combo:TComboBox);
procedure StyleLinuxMenuBackground(Menu:TListBox);
procedure StyleLinuxPasswordMask(Edit:TEdit;FontPixels:Integer=14);
procedure StyleLinuxButton(Button:TButton);
procedure StyleLinuxButtons(Owner:TComponent);
implementation
uses SysUtils,Math,Forms,Dynlibs,LMessages,qt5,qtwidgets,qtobjects,GuiButtonPalette;
type
  TLinuxMemoOutline=class(TComponent)
  private
    FMemo:TMemo;
    FTimer:TTimer;
    FPreviousProc:TWndMethod;
    FUpdating:Boolean;FLastColor:string;
    function NativeBorder:QWidgetH;
    procedure WindowProc(var Message:TLMessage);
  public
    constructor CreateFor(Memo:TMemo);
    destructor Destroy;override;
    procedure Update(Sender:TObject);
  end;
function CSSColor(Color:TColor):string;
var RGB:LongWord;
begin RGB:=ColorToRGB(Color);Result:='#'+IntToHex(RGB and 255,2)+IntToHex((RGB shr 8) and 255,2)+IntToHex((RGB shr 16) and 255,2);end;
var WindowPaletteValid:Boolean=False;LastWindowBackground,LastWindowSurface,LastWindowText,LastWindowBorder:TColor;
    LastFieldStyle:WideString;LastFieldBorder:TColor=clGray;
constructor TLinuxMemoOutline.CreateFor(Memo:TMemo);
begin
  inherited Create(Memo);Name:='LinuxMemoOutline';FMemo:=Memo;
  FPreviousProc:=FMemo.WindowProc;FMemo.WindowProc:=@WindowProc;
  FTimer:=TTimer.Create(Self);FTimer.Interval:=100;FTimer.OnTimer:=@Update;
end;
function TLinuxMemoOutline.NativeBorder:QWidgetH;
var Children:TPtrIntArray;I:Integer;N:WideString;Widget:QWidgetH;
begin
  Result:=nil;
  if not FMemo.HandleAllocated or (csDestroying in FMemo.ComponentState) or
    (csDestroyingHandle in FMemo.ControlState) then Exit;
  Widget:=TQtWidget(FMemo.Handle).Widget;if Widget=nil then Exit;
  { Query the current handle's children instead of retaining a Qt pointer
    across LCL handle recreation. Qt owns the outline with the memo widget. }
  QObject_children(QObjectH(Widget),@Children);
  for I:=0 to High(Children) do begin
    QObject_objectName(QObjectH(Children[I]),@N);
    if N='letsassistMemoOutline' then Exit(QWidgetH(Children[I]));
  end;
end;
procedure TLinuxMemoOutline.WindowProc(var Message:TLMessage);
begin
  FPreviousProc(Message);
  case Message.Msg of
    LM_SIZE,LM_SETFOCUS,LM_KILLFOCUS,CM_ENTER,CM_EXIT,CM_VISIBLECHANGED:Update(nil);
  end;
end;
procedure TLinuxMemoOutline.Update(Sender:TObject);
var Frame,Widget:QWidgetH;N,Style:WideString;Color:string;Created,Changed:Boolean;
begin
  if FUpdating or not FMemo.HandleAllocated or not FMemo.IsVisible or
    (csDestroying in FMemo.ComponentState) or (csDestroyingHandle in FMemo.ControlState) then Exit;
  FUpdating:=True;
  try
    Widget:=TQtWidget(FMemo.Handle).Widget;if Widget=nil then Exit;
    Frame:=NativeBorder;Created:=Frame=nil;
    if Created then begin
      Frame:=QWidget_Create(Widget);N:='letsassistMemoOutline';QObject_setObjectName(QObjectH(Frame),@N);
      QWidget_setFocusPolicy(Frame,QtNoFocus);
      QWidget_setAttribute(Frame,QtWA_TransparentForMouseEvents,True);
      QWidget_setAttribute(Frame,QtWA_StyledBackground,True);
      QWidget_setAutoFillBackground(Frame,False);
    end;
    if FMemo.Focused or QWidget_hasFocus(Widget) then Color:='#64b5f6' else Color:=CSSColor(LastFieldBorder);
    Changed:=Created or (QWidget_width(Frame)<>QWidget_width(Widget)) or (QWidget_height(Frame)<>QWidget_height(Widget));
    if Created or (Color<>FLastColor) then begin
      Style:=UTF8Decode('QWidget#letsassistMemoOutline { border: 1px solid '+Color+
        '; border-radius: 3px; background: transparent; }');
      QWidget_setStyleSheet(Frame,@Style);FLastColor:=Color;
    end;
    if Changed then QWidget_setGeometry(Frame,0,0,QWidget_width(Widget),QWidget_height(Widget));
    if not QWidget_isVisible(Frame) then QWidget_show(Frame);
    if Changed then QWidget_raise(Frame);
  finally FUpdating:=False;end;
end;
destructor TLinuxMemoOutline.Destroy;
var Frame:QWidgetH;
begin
  FTimer.Enabled:=False;FMemo.WindowProc:=FPreviousProc;
  Frame:=NativeBorder;if Frame<>nil then QWidget_Destroy(Frame);
  inherited Destroy;
end;
procedure StyleLinuxWindowPalette(Background,Surface,Text,Border:TColor);
type TRefresh=function:LongInt;cdecl;
var Palette:QPaletteH;LibraryHandle:TLibHandle;Refresh:TRefresh;
 procedure SetRole(Role:QPaletteColorRole;Value:TColor);
 var RGB:LongWord;Native:TQColor;
 begin
  RGB:=ColorToRGB(Value);QColor_fromRgb(@Native,RGB and 255,(RGB shr 8) and 255,(RGB shr 16) and 255);
  QPalette_setColor(Palette,Role,@Native);
 end;
begin
 if WindowPaletteValid and (Background=LastWindowBackground) and (Surface=LastWindowSurface) and
   (Text=LastWindowText) and (Border=LastWindowBorder) then Exit;
 Palette:=QPalette_Create();
 try
  QApplication_palette(Palette,QWidgetH(nil));
  SetRole(QPaletteWindow,Background);SetRole(QPaletteButton,Surface);
  SetRole(QPaletteBase,Surface);SetRole(QPaletteAlternateBase,Background);
  SetRole(QPaletteWindowText,Text);SetRole(QPaletteButtonText,Text);SetRole(QPaletteText,Text);
  SetRole(QPaletteLight,Border);SetRole(QPaletteMidlight,Border);
  SetRole(QPaletteMid,Border);SetRole(QPaletteDark,Border);SetRole(QPaletteShadow,Border);
  QApplication_setPalette(Palette);
  LibraryHandle:=LoadLibrary(ExtractFilePath(ParamStr(0))+'libletsassist_video.so');
  if LibraryHandle<>NilHandle then begin
   try
    Pointer(Refresh):=GetProcedureAddress(LibraryHandle,'la_linux_refresh_window_decorations');
    if Assigned(Refresh) then Refresh();
   finally UnloadLibrary(LibraryHandle);end;
  end;
  WindowPaletteValid:=True;LastWindowBackground:=Background;LastWindowSurface:=Surface;
  LastWindowText:=Text;LastWindowBorder:=Border;
 finally QPalette_Destroy(Palette);end;
end;
procedure StyleLinuxTextFields(Background,Text,Border:TColor);
var Style:WideString;Arrow:string;RGB:LongWord;
begin
  LastFieldBorder:=Border;
  RGB:=ColorToRGB(Background);
  if ((RGB and 255)+((RGB shr 8) and 255)+((RGB shr 16) and 255))>384 then Arrow:='chevron-down-on-light.png'
  else Arrow:='chevron-down-on-dark.png';
  Arrow:=ExtractFilePath(ExpandFileName(ParamStr(0)))+'controls/'+Arrow;
  Arrow:=StringReplace(StringReplace(Arrow,'\','\\',[rfReplaceAll]),'"','\"',[rfReplaceAll]);
  Style:=UTF8Decode('QLineEdit, QTextEdit, QPlainTextEdit, QComboBox { border: 1px solid '+CSSColor(Border)+
    '; border-radius: 3px; padding: 2px; background-color: '+CSSColor(Background)+'; color: '+CSSColor(Text)+'; } '+
    'QLineEdit:focus, QTextEdit:focus, QPlainTextEdit:focus, QComboBox:focus { border: 1px solid #64b5f6; } '+
    'QComboBox QLineEdit { border: none; padding: 0px; background-color: transparent; } '+
    'QComboBox::drop-down { subcontrol-origin: padding; subcontrol-position: top right; width: 20px; border: none; background: transparent; margin: 2px; } '+
    'QComboBox::down-arrow { image: url("'+Arrow+'"); width: 12px; height: 8px; }');
  if Style=LastFieldStyle then Exit;
  QApplication_setStyleSheet(QApplicationH(QCoreApplication_instance),@Style);
  LastFieldStyle:=Style;
end;
procedure CenterLinuxCombo(Combo:TComboBox);
var Edit:QLineEditH;View:QAbstractItemViewH;Item:QListWidgetItemH;I:Integer;Value:QVariantH;Font:QFontH;
begin
  Combo.HandleNeeded;
  Edit:=QComboBox_lineEdit(QComboBoxH(TQtWidget(Combo.Handle).Widget));
  if Edit<>nil then begin
    QWidget_setFont(QWidgetH(Edit),QWidget_font(TQtWidget(Combo.Handle).Widget));
    QLineEdit_setAlignment(Edit,QtAlignHCenter);
  end;
  Font:=QWidget_font(TQtWidget(Combo.Handle).Widget);
  View:=QComboBox_view(QComboBoxH(TQtWidget(Combo.Handle).Widget));
  QWidget_setFont(QWidgetH(View),Font);
  Value:=QVariant_Create(LongWord(QtAlignHCenter or QtAlignVCenter));
  try
    for I:=0 to Combo.Items.Count-1 do begin
      QComboBox_setItemData(QComboBoxH(TQtWidget(Combo.Handle).Widget),I,Value,QtTextAlignmentRole);
      if QObject_inherits(QObjectH(View),'QListWidget') then begin
        Item:=QListWidget_item(QListWidgetH(View),I);
        if Item<>nil then QListWidgetItem_setFont(Item,Font);
      end;
    end;
  finally QVariant_Destroy(Value);end;
end;
procedure PaintLinuxMenuOutline(Canvas:TCanvas;const Bounds:TRect;Stroke,Radius:Integer;Color:TColor);
var Painter:QPainterH;Path:QPainterPathH;Brush:QBrushH;NativeColor:TQColor;RGB:LongWord;
    Transform:QTransformH;SX,SY,DX,DY,L,T,R,B,TX,TY:Double;
begin
  Painter:=TQtDeviceContext(Canvas.Handle).Widget;
  Transform:=QPainter_deviceTransform(Painter);
  SX:=QTransform_m11(Transform);SY:=QTransform_m22(Transform);
  DX:=QTransform_dx(Transform);DY:=QTransform_dy(Transform);
  if (SX<=0) or (SY<=0) then Exit;
  { Align both contours to physical pixel edges, including each row's
    fractional translation. A logical 1px stroke is otherwise 1.25px at 125%. }
  L:=(Round(Bounds.Left*SX+DX)-DX)/SX;
  T:=(Round(Bounds.Top*SY+DY)-DY)/SY;
  R:=(Round(Bounds.Right*SX+DX)-DX)/SX;
  B:=(Round(Bounds.Bottom*SY+DY)-DY)/SY;
  TX:=Max(1,Round(Stroke*SX))/SX;TY:=Max(1,Round(Stroke*SY))/SY;
  Path:=QPainterPath_create;RGB:=ColorToRGB(Color);
  QColor_fromRgb(@NativeColor,RGB and 255,(RGB shr 8) and 255,(RGB shr 16) and 255);
  Brush:=QBrush_create(@NativeColor);
  QPainter_save(Painter);
  try
    QPainter_setRenderHint(Painter,QPainterAntialiasing,True);
    QPainterPath_setFillRule(Path,QtOddEvenFill);
    QPainterPath_addRoundedRect(Path,L,T,R-L,B-T,Radius,Radius);
    QPainterPath_addRoundedRect(Path,L+TX,T+TY,
      R-L-2*TX,B-T-2*TY,Max(0,Radius-TX),Max(0,Radius-TY));
    QPainter_fillPath(Painter,Path,Brush);
  finally QPainter_restore(Painter);QBrush_Destroy(Brush);QPainterPath_Destroy(Path);end;
end;
procedure StyleLinuxMenuBackground(Menu:TListBox);
var Style:WideString;Widget,Viewport:QWidgetH;
begin
  Menu.HandleNeeded;
  Widget:=TQtWidget(Menu.Handle).Widget;
  Viewport:=QAbstractScrollArea_viewport(QAbstractScrollAreaH(Widget));
  { Owner-drawn rows use the current LCL color. The otherwise empty Qt
    viewport must receive that same color on every live theme change. }
  Style:=UTF8Decode('background-color: '+CSSColor(Menu.Color)+';');
  QWidget_setStyleSheet(Viewport,@Style);
  QWidget_update(Viewport);
end;
procedure StyleLinuxPasswordMask(Edit:TEdit;FontPixels:Integer);
var Style:WideString;
begin
 if not Assigned(Edit) then Exit;
 Edit.HandleNeeded;
 { A fixed Unicode glyph removes the desktop style's password-character choice. }
 Style:='QLineEdit { font-family: "DejaVu Sans"; font-size: '+IntToStr(FontPixels)+'px; '+
   'lineedit-password-character: 9679; lineedit-password-mask-delay: 0; }';
 QWidget_setStyleSheet(TQtWidget(Edit.Handle).Widget,@Style);
end;
procedure StyleLinuxButton(Button:TButton);
var Style:WideString;Radius:Integer;
begin
  if Button=nil then Exit;
  { Qt LCL otherwise paints a rectangular custom-color background only when
    enabled, underneath the rounded stylesheet background. }
  Button.Color:=clBtnFace;
  Button.HandleNeeded;Radius:=Max(1,Round(Button.Height*BUTTON_CORNER_RADIUS_RATIO));
  Style:=UTF8Decode('QPushButton { color: '+CSSColor(BUTTON_TEXT)+'; background-color: '+CSSColor(BUTTON_NORMAL)+
    '; border: 1px solid transparent; border-radius: '+IntToStr(Radius)+'px; padding: 0px; } '+
    'QPushButton:hover { background-color: '+CSSColor(BUTTON_HOVER)+'; } '+
    'QPushButton:pressed { background-color: '+CSSColor(BUTTON_PRESSED)+'; } '+
    'QPushButton:disabled { background-color: '+CSSColor(BUTTON_DISABLED)+'; color: '+CSSColor(BUTTON_TEXT)+'; } '+
    'QPushButton:focus { border: 2px solid '+CSSColor(BUTTON_TEXT)+'; }');
  QWidget_setStyleSheet(TQtWidget(Button.Handle).Widget,@Style);
end;
procedure StyleLinuxButtons(Owner:TComponent);
var I,H:Integer;Entry:TCustomEdit;Host:TPanel;Form:TCustomForm;Reference:TComponent;Combo:TComboBox;Outline:TComponent;
begin
  if Owner=nil then Exit;
  if Owner is TMemo then begin
    TMemo(Owner).BorderStyle:=bsSingle;
    Outline:=Owner.FindComponent('LinuxMemoOutline');
    if Outline=nil then Outline:=TLinuxMemoOutline.CreateFor(TMemo(Owner));
    TLinuxMemoOutline(Outline).Update(nil);
  end;
  if Owner is TCustomEdit then begin
    Entry:=TCustomEdit(Owner);
    if (Entry.Parent is TPanel) and (Copy(Entry.Parent.Name,Length(Entry.Parent.Name)-4,5)='Field') then begin
      Host:=TPanel(Entry.Parent);Host.BevelOuter:=bvNone;
      Entry.BorderSpacing.Left:=0;Entry.BorderSpacing.Right:=0;
      Entry.AutoSize:=False;Entry.Align:=alClient;
      Entry.Constraints.SetInterfaceConstraints(0,Host.ClientHeight,0,Host.ClientHeight);
      Entry.SetBounds(0,0,Host.ClientWidth,Host.ClientHeight);
    end;
  end;
  if Owner is TEdit then
    if (TEdit(Owner).PasswordChar<>#0) or (TEdit(Owner).EchoMode=emPassword) then
      if (Owner.Name='CredentialEdit') or (Owner.Name='ProxyPassword') then
        StyleLinuxPasswordMask(TEdit(Owner),10)
      else StyleLinuxPasswordMask(TEdit(Owner));
  if Owner is TComboBox then begin
    Combo:=TComboBox(Owner);
    if (Combo.Name='ProxyType') or (Combo.Name='ComboMonitor') then begin
      Form:=GetParentForm(Combo);
      if Form<>nil then begin
        Reference:=Form.FindComponent('ListeningPortField');
        if Reference is TPanel then begin
          H:=TPanel(Reference).Height;
          if Combo.Name='ComboMonitor' then H:=Round(H*36/40);
          Combo.AutoSize:=False;Combo.Constraints.SetInterfaceConstraints(0,H,0,H);Combo.Height:=H;
        end;
      end;
    end;
  end;
  if Owner is TButton then StyleLinuxButton(TButton(Owner));
  for I:=0 to Owner.ComponentCount-1 do StyleLinuxButtons(Owner.Components[I]);
end;
end.
