unit MacControlMetrics;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses Classes, StdCtrls, ExtCtrls;
procedure ApplyMacEntryMetrics(Entry:TComboBox;Field:TPanel);
function DisplayMacIdentity(const Value:string):string;
procedure ClearMacEditBackground(Edit:TEdit);
procedure ApplyMacTextFocusStyle(Root:TComponent);
implementation
uses CocoaAll, CocoaUtils, CocoaComboBox, Controls, Graphics, MacTextFocusStyle, LetsAssistTheme;
type
  TPlainComboCell=objcclass(TCocoaComboBoxCell)
    EntryFrameView:NSView; { Non-owning: the LFM field owns the combo. }
    PopupCursorView:NSView;
    PopupCursorArea:NSTrackingArea;
    PopupCursorTimer:NSTimer;
    PopupTracking:Boolean;
    function tableView_dataCellForTableColumn_row(Table:NSTableView;
      Column:NSTableColumn;Row:NSInteger):NSCell;override;
    procedure configurePopup(Table:NSTableView);message 'configurePopup:';
    procedure popupCursorTick(Timer:NSTimer);message 'popupCursorTick:';
    procedure drawWithFrame_inView(R:NSRect;View:NSView);override;
    function trackMouse_inRect_ofView_untilMouseUp(Event:NSEvent;R:NSRect;
      View:NSView;UntilUp:ObjCBOOL):ObjCBOOL;override;
    procedure popupWindowUpdated(Note:NSNotification);message 'popupWindowUpdated:';
    procedure popupWillOpen(Note:NSNotification);message 'popupWillOpen:';
    procedure beginPopupTracking;message 'beginPopupTracking';
    procedure popupDismissed(Note:NSNotification);message 'popupDismissed:';
    procedure cursorUpdate(Event:NSEvent);message 'cursorUpdate:';
    procedure mouseEntered(Event:NSEvent);message 'mouseEntered:';
    procedure clearPopupCursor;message 'clearPopupCursor';
    procedure dealloc;override;
  end;
function FindComboTable(View:NSView;Cell:NSComboBoxCell):NSTableView;
var I:Integer;
begin
  Result:=nil;
  if View.isKindOfClass(NSTableView) and
    (NSObject(NSTableView(View).dataSource)=Cell) then Exit(NSTableView(View));
  for I:=0 to Integer(View.subviews.count)-1 do begin
    Result:=FindComboTable(NSView(View.subviews.objectAtIndex(I)),Cell);
    if Assigned(Result) then Exit;
  end;
end;
procedure TPlainComboCell.clearPopupCursor;
begin
  if Assigned(PopupCursorTimer) then begin
    PopupCursorTimer.invalidate;PopupCursorTimer.release;PopupCursorTimer:=nil;
  end;
  if Assigned(PopupCursorView) then begin
    PopupCursorView.removeTrackingArea(PopupCursorArea);
    PopupCursorArea.release;PopupCursorArea:=nil;
    PopupCursorView.release;PopupCursorView:=nil;
  end;
end;
procedure TPlainComboCell.popupDismissed(Note:NSNotification);
begin
  PopupTracking:=False;clearPopupCursor;
end;
procedure TPlainComboCell.popupWillOpen(Note:NSNotification);
begin
  beginPopupTracking;
end;
procedure TPlainComboCell.beginPopupTracking;
begin
  if PopupTracking then Exit;
  PopupTracking:=True;
  PopupCursorTimer:=NSTimer.timerWithTimeInterval_target_selector_userInfo_repeats(
    0.02,Self,ObjCSelector('popupCursorTick:'),nil,True);
  PopupCursorTimer.retain;
  NSRunLoop.currentRunLoop.addTimer_forMode(PopupCursorTimer,NSEventTrackingRunLoopMode);
  NSRunLoop.currentRunLoop.addTimer_forMode(PopupCursorTimer,NSRunLoopCommonModes);
end;
function TPlainComboCell.trackMouse_inRect_ofView_untilMouseUp(Event:NSEvent;
  R:NSRect;View:NSView;UntilUp:ObjCBOOL):ObjCBOOL;
begin
  beginPopupTracking;
  try
    Result:=inherited trackMouse_inRect_ofView_untilMouseUp(Event,R,View,UntilUp);
  finally
    { Window updates can still occur between WillDismiss and orderOut.
      Remove any tracking reinstalled during that final native update. }
    PopupTracking:=False;clearPopupCursor;
  end;
end;
procedure TPlainComboCell.cursorUpdate(Event:NSEvent);
begin
  { The popup is not necessarily a key window on Monterey. Keep its cursor
    independent of the editable field, without changing the field editor's
    own I-beam rectangles or using a process-wide cursor override. }
  if Assigned(PopupCursorView) and Assigned(PopupCursorView.window) and
    PopupCursorView.window.isVisible then
    NSCursor.arrowCursor.set_;
end;
procedure TPlainComboCell.mouseEntered(Event:NSEvent);
begin
  cursorUpdate(Event);
end;
function TPlainComboCell.tableView_dataCellForTableColumn_row(Table:NSTableView;
  Column:NSTableColumn;Row:NSInteger):NSCell;
begin
  { The public table delegate supplies the actual list on every supported
    AppKit version, before its row is drawn. No private window/class lookup. }
  configurePopup(Table);
  Result:=inherited tableView_dataCellForTableColumn_row(Table,Column,Row);
  { Preserve the approved list typography: the stock LCL item cell starts
    with the system font and left alignment, unlike our centred combo. }
  Result.setFont(font);Result.setAlignment(alignment);
end;
procedure TPlainComboCell.popupCursorTick(Timer:NSTimer);
var R:NSRect;P:NSPoint;
begin
  { Monterey's combo tracking loop can retain the editor cursor without
    delivering cursorUpdate. Scope the fallback to this visible list only. }
  if not PopupTracking or not Assigned(PopupCursorView) or
    not Assigned(PopupCursorView.window) or not PopupCursorView.window.isVisible then Exit;
  R:=PopupCursorView.convertRect_toView(PopupCursorView.bounds,nil);
  R:=PopupCursorView.window.convertRectToScreen(R);P:=NSEvent.mouseLocation;
  if NSPointInRect(P,R) then NSCursor.arrowCursor.set_;
end;
procedure TPlainComboCell.popupWindowUpdated(Note:NSNotification);
var Table:NSTableView;
begin
  if not PopupTracking or not Note.object_.isKindOfClass(NSWindow) then Exit;
  if (NSWindow(Note.object_).styleMask and NSTitledWindowMask)<>0 then Exit;
  Table:=FindComboTable(NSWindow(Note.object_).contentView,Self);
  if Assigned(Table) then configurePopup(Table);
end;
procedure TPlainComboCell.configurePopup(Table:NSTableView);
var Scroll:NSScrollView;Insets:NSEdgeInsets;Rows:NSInteger;Padding:Double;
  Popup:NSWindow;FieldRect,PopupRect:NSRect;
begin
  if not PopupTracking or not Assigned(Table.window) then Exit;
  { The delegate identifies our list directly. Popup style masks vary
    between AppKit releases; do not require a zero borderless mask here. }
  if Assigned(EntryFrameView) and (Table.window=EntryFrameView.window) then Exit;
  Popup:=Table.window;
  if Assigned(EntryFrameView) and Assigned(EntryFrameView.window) then begin
    { Match the visible LFM field, not the wider native combo hit area.
      Both rectangles are in Cocoa screen points, including on Retina. }
    FieldRect:=EntryFrameView.convertRect_toView(EntryFrameView.bounds,nil);
    FieldRect:=EntryFrameView.window.convertRectToScreen(FieldRect);
    PopupRect:=Popup.frame;
    if (Abs(PopupRect.origin.x-FieldRect.origin.x)>0.01) or
      (Abs(PopupRect.size.width-FieldRect.size.width)>0.01) then begin
      PopupRect.origin.x:=FieldRect.origin.x;
      PopupRect.size.width:=FieldRect.size.width;
      Popup.setFrame_display(PopupRect,False);
    end;
  end;
  Scroll:=Table.enclosingScrollView;
  if not Assigned(Scroll) then Exit;
  if PopupCursorView<>Scroll.contentView then begin
    if Assigned(PopupCursorView) then begin
      PopupCursorView.removeTrackingArea(PopupCursorArea);
      PopupCursorArea.release;PopupCursorView.release;
    end;
    PopupCursorView:=Scroll.contentView;PopupCursorView.retain;
    PopupCursorArea:=NSTrackingArea.alloc.initWithRect_options_owner_userInfo(
      NSZeroRect,NSTrackingCursorUpdate or NSTrackingMouseEnteredAndExited or
      NSTrackingActiveInActiveApp or NSTrackingInVisibleRect,Self,nil);
    PopupCursorView.addTrackingArea(PopupCursorArea);
  end;
  Rows:=Table.numberOfRows;
  if Rows>numberOfVisibleItems then Rows:=numberOfVisibleItems;
  if Rows<=0 then Exit;
  { AppKit can reserve extra height below the rows while leaving the top
    inset at zero. Redistribute that existing space, in Cocoa points, without
    changing the popup height, row metrics or native selection machinery. }
  Padding:=(Scroll.contentView.bounds.size.height-
    Rows*(Table.rowHeight+Table.intercellSpacing.height))/2;
  if (Padding<0) or (Padding>Table.rowHeight/2) then Exit;
  Insets:=Scroll.contentInsets;
  if (Abs(Insets.top-Padding)<0.01) and
    (Abs(Insets.bottom-Padding)<0.01) then Exit;
  Insets.top:=Padding;Insets.bottom:=Padding;
  Scroll.setAutomaticallyAdjustsContentInsets(False);
  Scroll.setContentInsets(Insets);
end;
procedure TPlainComboCell.dealloc;
begin
  NSNotificationCenter.defaultCenter.removeObserver(Self);
  clearPopupCursor;
  inherited dealloc;
end;
procedure RestoreNativeComboEditor(Combo:NSComboBox);
var Editor:NSText;Clip:NSView;B,TextRect,TitleRect:NSRect;
begin
  Editor:=Combo.currentEditor;
  if not Assigned(Editor) then Exit;
  Clip:=Editor.superview;
  if not Assigned(Clip) or not Clip.isKindOfClass(NSClipView) then Exit;
  { AppKit reserves an arrow inset and a stock title height for editing.
    Match the resting text rectangle, including after dropdown selection. }
  TextRect:=Combo.cell.drawingRectForBounds(Combo.bounds);
  TitleRect:=Combo.cell.titleRectForBounds(Combo.bounds);
  B:=TextRect;
  { Keep AppKit's arrow hit area outside the editor's clip view. The text
    container retains the full resting width for unchanged centring. }
  B.size.width:=TitleRect.origin.x+TitleRect.size.width-B.origin.x;
  B:=Clip.superview.convertRect_fromView(B,Combo);
  if NSEqualRects(Clip.frame,B) then Exit;
  Clip.setFrame(B);
  B:=Editor.frame;B.origin.y:=0;B.origin.x:=0;
  B.size:=TextRect.size;Editor.setFrame(B);
  NSTextView(Editor).textContainer.setContainerSize(NSMakeSize(B.size.width,
    NSTextView(Editor).textContainer.containerSize.height));
  Clip.setBoundsOrigin(NSMakePoint(0,0));
end;
procedure ClearMacEditBackground(Edit:TEdit);
var Editor:NSText;Clip:NSView;
begin
  if Edit.HandleAllocated then begin
    NSTextField(Edit.Handle).setDrawsBackground(False);
    NSView(Edit.Handle).setFocusRingType(NSFocusRingTypeNone);
    { OnShow may already have focused the secure editor. AppKit copied the
      old background into its clip view; changing only the field leaves an
      opaque rectangle until focus leaves and returns. }
    Editor:=NSTextField(Edit.Handle).currentEditor;
    if Assigned(Editor) then begin
      Clip:=Editor.superview;
      if Assigned(Clip) and Clip.isKindOfClass(NSClipView) then
        NSClipView(Clip).setDrawsBackground(False);
    end;
  end;
end;
procedure ApplyMacTextFocusStyle(Root:TComponent);
var I:Integer; C:TComponent; Scroll:NSScrollView; Color:NSColor;
begin
  for I:=0 to Root.ComponentCount-1 do begin
    C:=Root.Components[I];
    if (C is TPanel) and (Pos('Field',C.Name)>0) and
      (TPanel(C).BevelOuter<>bvNone) then begin
      { Avoid NSBox's native fill in both themes. The native decoration
        draws the same rounded path for resting and focused fields; suppress
        the rectangular LCL bevel without changing client bounds or padding. }
      TPanel(C).BevelColor:=TPanel(C).Color;
    end;
    if (C is TListBox) or (C is TMemo) then begin
      TWinControl(C).HandleNeeded;
      Scroll:=NSScrollView(TWinControl(C).Handle);
      Color:=TCocoaColorUtil.toColor(ColorToRGB(TControl(C).Color));
      { LCL paints owner-drawn rows, but Cocoa owns the empty area below them
        and the clip view surrounding a short memo document. }
      Scroll.setBackgroundColor(Color);Scroll.setDrawsBackground(True);
      Scroll.contentView.setBackgroundColor(Color);
      Scroll.contentView.setDrawsBackground(True);
      if Scroll.documentView.isKindOfClass(NSTableView) then
        NSTableView(Scroll.documentView).setBackgroundColor(Color);
    end;
    if (C is TCustomEdit) and (C is TWinControl) then begin
      TWinControl(C).HandleNeeded;
      { Prepare borderless LFM editors before AppKit creates their first
        field editor, including controls on initially hidden Settings pages. }
      if (C is TEdit) and (TEdit(C).BorderStyle=bsNone) then
        ClearMacEditBackground(TEdit(C));
      StyleMacTextFocus(TWinControl(C));
    end else if (C is TComboBox) and TComboBox(C).HandleAllocated then
      StyleMacTextFocus(TComboBox(C));
  end;
end;
procedure TPlainComboCell.drawWithFrame_inView(R:NSRect;View:NSView);
var Arrow:NSBezierPath;X,Y:Double;TextCell:NSTextFieldCell;
begin
  { The LFM panel supplies the only border. A native text cell uses the font's
    line height instead of the combo's stock title height. Its rectangle is
    also used by the editor, so focus does not move text or its placeholder. }
  if View.isKindOfClass(NSComboBox) then RestoreNativeComboEditor(NSComboBox(View));
  if not Assigned(NSComboBox(View).currentEditor) then begin
    TextCell:=NSTextFieldCell.alloc.initTextCell(stringValue);
    try
      TextCell.setFont(font);TextCell.setAlignment(alignment);
      TextCell.setPlaceholderString(placeholderString);
      TextCell.setTextColor(textColor);TextCell.setEnabled(isEnabled);
      TextCell.setScrollable(True);TextCell.setWraps(False);TextCell.setUsesSingleLineMode(True);
      TextCell.drawInteriorWithFrame_inView(drawingRectForBounds(R),View);
    finally TextCell.release;end;
  end;
  { Only the dropdown indicator is painted here; native NSComboBox still
    owns editing, hit testing, list presentation and selection. }
  if isEnabled then NSColor.controlTextColor.setStroke else NSColor.disabledControlTextColor.setStroke;
  X:=R.origin.x+R.size.width-12;Y:=R.origin.y+R.size.height/2;
  Arrow:=NSBezierPath.bezierPath;
  Arrow.moveToPoint(NSMakePoint(X-3,Y-1));
  Arrow.lineToPoint(NSMakePoint(X,Y+2));
  Arrow.lineToPoint(NSMakePoint(X+3,Y-1));
  Arrow.setLineWidth(1.5);Arrow.stroke;
end;
function DisplayMacIdentity(const Value:string):string;
var I:Integer;
begin
  Result:='';
  for I:=1 to Length(Value) do begin
    if (I>1) and ((I-1) mod 3=0) then Result:=Result+' ';
    Result:=Result+Value[I];
  end;
end;
procedure ApplyMacEntryMetrics(Entry:TComboBox;Field:TPanel);
var Combo:NSComboBox;Old:NSComboBoxCell;Cell:TPlainComboCell;
begin
  if Entry.HandleAllocated then begin
    Combo:=NSComboBox(Entry.Handle);
    if not Combo.cell.isKindOfClass(TPlainComboCell) then begin
      Old:=NSComboBoxCell(Combo.cell);
      Cell:=TPlainComboCell.alloc.initTextCell(Old.stringValue);
      Cell.setFont(Old.font);Cell.setEditable(Old.isEditable);
      Cell.setSelectable(Old.isSelectable);Cell.setEnabled(Old.isEnabled);
      Cell.setPlaceholderString(Old.placeholderString);
      Cell.setTarget(Old.target);Cell.setAction(Old.action);
      Cell.setUsesDataSource(True);Cell.setDataSource(Old.dataSource);
      Cell.setScrollable(True);Cell.setWraps(False);Cell.setUsesSingleLineMode(True);
      Combo.setCell(Cell);Cell.release;
      NSNotificationCenter.defaultCenter.addObserver_selector_name_object(Cell,
        ObjCSelector('popupWindowUpdated:'),NSWindowDidUpdateNotification,nil);
      NSNotificationCenter.defaultCenter.addObserver_selector_name_object(Cell,
        ObjCSelector('popupWillOpen:'),NSComboBoxWillPopUpNotification,Combo);
      NSNotificationCenter.defaultCenter.addObserver_selector_name_object(Cell,
        ObjCSelector('popupDismissed:'),NSComboBoxWillDismissNotification,Combo);
    end;
    TPlainComboCell(Combo.cell).EntryFrameView:=NSView(Field.Handle);
    { Use the same shared palette as the password dialog, not the system
      appearance (which may differ from the application's selected theme). }
    Field.Color:=THEME_FIELD;
    { Rounded Cocoa combo bezels keep a fixed visual height. The LFM panel
      supplies the full-height background while retaining the native editor,
      dropdown, accessibility and backing-scale handling. }
    Combo.setAlignment(TCocoaTypeUtil.toAlignment(taCenter));
    if Assigned(Combo.currentEditor) then Combo.currentEditor.setAlignment(TCocoaTypeUtil.toAlignment(taCenter));
    Combo.setDrawsBackground(False);
    Combo.setFocusRingType(NSFocusRingTypeNone);
    Combo.setBezeled(False);
    Combo.setBordered(False);
    { Bounds and vertical placement belong to LCL: direct NSView frame
      coordinates use the parent's Cocoa orientation and must not be mixed
      with the top-down coordinates stored in the form resource. }
  end;
end;
end.
