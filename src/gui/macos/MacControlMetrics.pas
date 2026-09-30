unit MacControlMetrics;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses Classes, StdCtrls, ExtCtrls;
procedure ApplyMacEntryMetrics(Entry:TComboBox;Field:TPanel);
function DisplayMacIdentity(const Value:string):string;
procedure ClearMacEditBackground(Edit:TEdit);
procedure ApplyMacTextFocusStyle(Root:TComponent);
implementation
uses CocoaAll, CocoaUtils, Controls, Graphics, MacTextFocusStyle, LetsAssistTheme;
type
  TPlainComboCell=objcclass(NSComboBoxCell)
    EntryFrameView:NSView; { Non-owning: the LFM field owns the combo. }
    procedure drawWithFrame_inView(R:NSRect;View:NSView);override;
    procedure popupWindowUpdated(Note:NSNotification);message 'popupWindowUpdated:';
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
procedure TPlainComboCell.popupWindowUpdated(Note:NSNotification);
var Table:NSTableView;Scroll:NSScrollView;Insets:NSEdgeInsets;
  Rows:NSInteger;Padding:Double;
  Popup:NSWindow;FieldRect,PopupRect:NSRect;
begin
  if not Note.object_.isKindOfClass(NSWindow) then Exit;
  if NSWindow(Note.object_).styleMask<>NSBorderlessWindowMask then Exit;
  Table:=FindComboTable(NSWindow(Note.object_).contentView,Self);
  if not Assigned(Table) or (Table.numberOfRows=0) then Exit;
  if Assigned(EntryFrameView) and Assigned(EntryFrameView.window) then begin
    { Match the visible LFM field, not the wider native combo hit area.
      Both rectangles are in Cocoa screen points, including on Retina. }
    Popup:=NSWindow(Note.object_);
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
