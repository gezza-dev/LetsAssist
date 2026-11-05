unit GuiLayout;

{$mode objfpc}{$H+}
{$IFDEF DARWIN}{$modeswitch objectivec1}{$ENDIF}

interface

uses Classes, Types, Controls, Forms, StdCtrls, ExtCtrls, Graphics,
  LMessages;

type
  { All designed controls remain standard LCL components. This runtime adapter
    supplies the Win32 editable combo geometry that the native widget lacks.
    It does not create or replace any visual control. }
  TEditableComboLayout = class
  private
    FCombo: TComboBox;
    FHost: TPanel;
    FPreviousProc: TWndMethod;
    FUpdating: Boolean;
    procedure WindowProc(var Msg: TLMessage);
    procedure PaintPadding(ADC: PtrUInt = 0);
  public
    constructor Create(ACombo: TComboBox; AHost: TPanel);
    destructor Destroy; override;
    procedure Update;
  end;

procedure MinimizeForm(AForm: TForm);
procedure RestoreMinimizedForm(AForm: TForm; FocusControl:TWinControl=nil; ForceRestore:Boolean=False);
procedure FitChoiceCombo(ACombo: TComboBox);
procedure CenterEdit(AEdit: TEdit; AHost: TPanel);
procedure FitFormToWorkArea(AForm: TForm; var AUpdating: Boolean);

implementation

{$IFDEF LINUX}uses qt5,qtwidgets;{$ENDIF}
{$IFDEF WINDOWS}
uses Windows;
{$ENDIF}
{$IFDEF DARWIN}
uses CocoaAll, CocoaWSForms;
{$ENDIF}

type
  TRestoredFormFocus=class(TComponent)
  private
    FControl:TWinControl;
    procedure Apply(Data:PtrInt);
  protected
    procedure Notification(AComponent:TComponent;Operation:TOperation);override;
  public
    constructor Create(AForm:TForm;AControl:TWinControl);reintroduce;
    destructor Destroy;override;
  end;

constructor TRestoredFormFocus.Create(AForm:TForm;AControl:TWinControl);
begin
  inherited Create(AForm);FControl:=AControl;FControl.FreeNotification(Self);
  Application.QueueAsyncCall(@Apply,0);
end;
destructor TRestoredFormFocus.Destroy;
begin Application.RemoveAsyncCalls(Self);inherited Destroy;end;
procedure TRestoredFormFocus.Notification(AComponent:TComponent;Operation:TOperation);
begin
  if (Operation=opRemove) and (AComponent=FControl) then FControl:=nil;
  inherited Notification(AComponent,Operation);
end;
procedure TRestoredFormFocus.Apply(Data:PtrInt);
begin
  { Cocoa restores its previous first responder during deminiaturization.
    Apply the requested application focus again after that notification. }
  try
    if Assigned(FControl) and TForm(Owner).Visible and FControl.CanFocus then
      FControl.SetFocus;
  finally Free;end;
end;

procedure MinimizeForm(AForm: TForm);
{$IFDEF DARWIN}var Native: NSWindow;{$ENDIF}
begin
  {$IFDEF DARWIN}
  { LCL can update WindowState without miniaturizing its owning Cocoa window.
    Address that window explicitly, keeping session policy in the controller. }
  if AForm.HandleAllocated then begin
    Native := TCocoaWSCustomForm.GetWindowFromHandle(AForm);
    if Assigned(Native) then begin
      if not Native.isMiniaturized then Native.miniaturize(nil);
      Exit; { Let Cocoa's notification synchronize the LCL state. }
    end;
  end;
  {$ENDIF}
  AForm.WindowState := wsMinimized;
end;

{ Shared Windows behavior: restore only if the session left the form minimized. }
procedure RestoreMinimizedForm(AForm: TForm; FocusControl:TWinControl; ForceRestore:Boolean);
{$IFDEF DARWIN}var Native: NSWindow;{$ENDIF}
{$IFDEF LINUX}var NativeMinimized:Boolean;{$ENDIF}
begin
  if Assigned(FocusControl) and FocusControl.CanFocus then
    AForm.ActiveControl:=FocusControl;
  {$IFDEF DARWIN}
  Native := nil;
  if AForm.HandleAllocated then Native := TCocoaWSCustomForm.GetWindowFromHandle(AForm);
  if Assigned(Native) and Native.isMiniaturized then Native.deminiaturize(nil)
  else
  {$ENDIF}
  {$IFDEF LINUX}
  NativeMinimized:=AForm.HandleAllocated and QWidget_isMinimized(TQtWidget(AForm.Handle).Widget);
  if not ForceRestore and (AForm.WindowState<>wsMinimized) and not NativeMinimized then Exit;
  {$ELSE}
  if AForm.WindowState <> wsMinimized then Exit;
  {$ENDIF}
  {$IFDEF LINUX}AForm.Hide;{$ENDIF}
  AForm.WindowState := wsNormal;
  {$IFDEF LINUX}
  QWidget_showNormal(TQtWidget(AForm.Handle).Widget);
  AForm.Show;
  {$ENDIF}
  AForm.BringToFront;
  if Assigned(FocusControl) then begin
    if FocusControl.CanFocus then FocusControl.SetFocus;
    TRestoredFormFocus.Create(AForm,FocusControl);
  end;
end;

procedure CenterEdit(AEdit: TEdit; AHost: TPanel);
var W, H, Inset: Integer;
begin
  if not Assigned(AEdit) or not AEdit.HandleAllocated then Exit;
  W := 0; H := 0;
  AEdit.GetPreferredSize(W, H);
  if H <= 0 then H := AEdit.Height;
  Inset := AEdit.BorderSpacing.Left;
  AEdit.SetBounds(Inset, (AHost.ClientHeight - H) div 2,
    AHost.ClientWidth - Inset - AEdit.BorderSpacing.Right, H);
end;

procedure FitChoiceCombo(ACombo: TComboBox);
var H: Integer;
{$IFDEF WINDOWS} R: TRect; DC: HDC; OldFont: HGDIOBJ;
  Metrics: TTextMetric; {$ENDIF}
begin
  if not Assigned(ACombo) then Exit;
  ACombo.HandleNeeded;
  ACombo.Canvas.Font.Assign(ACombo.Font);
  H := ACombo.Canvas.TextHeight('Ag');
  {$IFDEF WINDOWS}
  DC := GetDC(ACombo.Handle);
  if DC <> 0 then
  try
    OldFont := SelectObject(DC, SendMessage(ACombo.Handle, WM_GETFONT, 0, 0));
    try
      if GetTextMetrics(DC, Metrics) then H := Metrics.tmHeight;
    finally SelectObject(DC, OldFont); end;
  finally ReleaseDC(ACombo.Handle, DC); end;
  {$ENDIF}
  H := H + H div 4 + 4;
  if ACombo.ItemHeight <> H then ACombo.ItemHeight := H;
  {$IFDEF WINDOWS}
  SendMessage(ACombo.Handle, CB_SETITEMHEIGHT, WPARAM(-1), H);
  SendMessage(ACombo.Handle, CB_SETITEMHEIGHT, 0, H);
  if GetWindowRect(ACombo.Handle, R) then
  begin
    H := R.Bottom - R.Top;
    ACombo.Constraints.SetInterfaceConstraints(0, H, 0, H);
    ACombo.Height := H;
  end;
  {$ENDIF}
end;

procedure FitFormToWorkArea(AForm: TForm; var AUpdating: Boolean);
var Area: TRect; W, H, X, Y: Integer;
begin
  if AUpdating or not AForm.HandleAllocated or
    (AForm.WindowState <> wsNormal) then Exit;
  AUpdating := True;
  try
    Area := AForm.Monitor.WorkareaRect;
    W := AForm.Width;
    H := AForm.Height;
    if W > Area.Width then W := Area.Width;
    if H > Area.Height then H := Area.Height;
    X := AForm.Left;
    Y := AForm.Top;
    if X + W > Area.Right then X := Area.Right - W;
    if Y + H > Area.Bottom then Y := Area.Bottom - H;
    if X < Area.Left then X := Area.Left;
    if Y < Area.Top then Y := Area.Top;
    AForm.SetBounds(X, Y, W, H);
  finally
    AUpdating := False;
  end;
end;

constructor TEditableComboLayout.Create(ACombo: TComboBox; AHost: TPanel);
begin
  inherited Create;
  FCombo := ACombo;
  FHost := AHost;
  FPreviousProc := FCombo.WindowProc;
  FCombo.WindowProc := @WindowProc;
end;

destructor TEditableComboLayout.Destroy;
begin
  FCombo.WindowProc := FPreviousProc;
  inherited Destroy;
end;

procedure TEditableComboLayout.Update;
{$IFDEF WINDOWS}
var R: TRect; Info: TComboBoxInfo; DC: HDC; OldFont: HGDIOBJ;
  Metrics: TTextMetric; Delta, H: Integer; Style: PtrInt;
{$ENDIF}
begin
  if FUpdating or not FCombo.HandleAllocated then Exit;
  FUpdating := True;
  try
    {$IFDEF WINDOWS}
    if GetWindowRect(FCombo.Handle, R) then
    begin
      Delta := FHost.ClientHeight - (R.Bottom - R.Top);
      H := SendMessage(FCombo.Handle, CB_GETITEMHEIGHT, WPARAM(-1), 0) + Delta;
      if (Delta <> 0) and (H > 0) then
        SendMessage(FCombo.Handle, CB_SETITEMHEIGHT, WPARAM(-1), H);
    end;
    FCombo.Constraints.SetInterfaceConstraints(0, FHost.ClientHeight,
      0, FHost.ClientHeight);
    FCombo.SetBounds(0, 0, FHost.ClientWidth, FHost.ClientHeight);
    FillChar(Info, SizeOf(Info), 0);
    Info.cbSize := SizeOf(Info);
    if GetComboBoxInfo(FCombo.Handle, @Info) and (Info.hwndItem <> 0) then
    begin
      Style := GetWindowLongPtr(Info.hwndItem, GWL_STYLE);
      if (Style and (ES_CENTER or ES_RIGHT)) <> ES_CENTER then
      begin
        SetWindowLongPtr(Info.hwndItem, GWL_STYLE,
          (Style and not PtrInt(ES_CENTER or ES_RIGHT)) or ES_CENTER);
        SetWindowPos(Info.hwndItem, 0, 0, 0, 0, 0,
          SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED);
      end;
      DC := GetDC(Info.hwndItem);
      if DC <> 0 then
      try
        OldFont := SelectObject(DC, SendMessage(Info.hwndItem, WM_GETFONT, 0, 0));
        try
          if GetTextMetrics(DC, Metrics) then
            SetWindowPos(Info.hwndItem, 0, Info.rcItem.Left,
              (FHost.ClientHeight - Metrics.tmHeight) div 2,
              Info.rcItem.Right - Info.rcItem.Left, Metrics.tmHeight,
              SWP_NOZORDER or SWP_NOACTIVATE);
        finally SelectObject(DC, OldFont); end;
      finally ReleaseDC(Info.hwndItem, DC); end;
    end;
    {$ENDIF}
  finally FUpdating := False; end;
end;

procedure TEditableComboLayout.PaintPadding(ADC: PtrUInt);
{$IFDEF WINDOWS}
var Info: TComboBoxInfo; R, Area: TRect; DC: HDC;
  Brush: HBRUSH; Saved, Border: Integer;
{$ENDIF}
begin
  {$IFDEF WINDOWS}
  FillChar(Info, SizeOf(Info), 0);
  Info.cbSize := SizeOf(Info);
  if not GetComboBoxInfo(FCombo.Handle, @Info) or
    not GetWindowRect(Info.hwndItem, R) then Exit;
  MapWindowPoints(0, FCombo.Handle, R, 2);
  DC := HDC(ADC);
  if DC = 0 then DC := GetDC(FCombo.Handle);
  if DC = 0 then Exit;
  Saved := SaveDC(DC);
  Brush := CreateSolidBrush(ColorToRGB(FCombo.Color));
  try
    Border := Info.rcItem.Left;
    Area := Types.Rect(Border, Border, Info.rcItem.Right,
      FCombo.ClientHeight - Border);
    ExcludeClipRect(DC, R.Left, R.Top, R.Right, R.Bottom);
    Windows.FillRect(DC, Area, Brush);
  finally
    DeleteObject(Brush);
    RestoreDC(DC, Saved);
    if ADC = 0 then ReleaseDC(FCombo.Handle, DC);
  end;
  {$ENDIF}
end;

procedure TEditableComboLayout.WindowProc(var Msg: TLMessage);
begin
  FPreviousProc(Msg);
  case Msg.Msg of
    LM_SIZE, LM_SETFONT: Update;
    LM_PAINT: PaintPadding;
    {$IFDEF WINDOWS}
    WM_PRINT, WM_PRINTCLIENT: PaintPadding(Msg.WParam);
    {$ENDIF}
  end;
end;

end.
