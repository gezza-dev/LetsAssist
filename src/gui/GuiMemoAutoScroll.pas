unit GuiMemoAutoScroll;
{$mode objfpc}{$H+}
interface
uses Classes,StdCtrls,ExtCtrls;
type
  TNativeMemoAutoScroll=class(TComponent)
  private
    FMemo:TMemo;FTimer:TTimer;FDirty:Boolean;
    FWidth,FHeight,FFontHeight:Integer;FHandle:PtrUInt;
    procedure Changed(Sender:TObject);
    procedure Update(Sender:TObject);
  protected
    procedure Notification(AComponent:TComponent;Operation:TOperation);override;
  public
    constructor CreateBound(AOwner:TComponent;Memo:TMemo);
    destructor Destroy;override;
  end;
implementation
uses Controls,Graphics,SysUtils,Math {$IFDEF WINDOWS},Windows{$ENDIF};
{$IFDEF WINDOWS}
type TNativeScrollBarInfo=record
  cbSize:DWORD;rcScrollBar:Windows.TRect;
  dxyLineButton,xyThumbTop,xyThumbBottom,reserved:LongInt;
  rgstate:array[0..5] of DWORD;
end;
function GetNativeScrollBarInfo(Wnd:HWND;ObjectID:LongInt;var Info:TNativeScrollBarInfo):BOOL;stdcall;external 'user32.dll' name 'GetScrollBarInfo';
const OBJID_VSCROLL=-5;OBJID_HSCROLL=-6;
{$ENDIF}
constructor TNativeMemoAutoScroll.CreateBound(AOwner:TComponent;Memo:TMemo);
begin
  inherited Create(AOwner);FMemo:=Memo;FMemo.FreeNotification(Self);FDirty:=True;
  FMemo.OnChange:=@Changed;FMemo.OnResize:=@Changed;
  FTimer:=TTimer.Create(Self);FTimer.Interval:=100;FTimer.OnTimer:=@Update;
end;
destructor TNativeMemoAutoScroll.Destroy;
begin
  FTimer.Enabled:=False;
  if Assigned(FMemo) then begin FMemo.OnChange:=nil;FMemo.OnResize:=nil;end;
  inherited Destroy;
end;
procedure TNativeMemoAutoScroll.Notification(AComponent:TComponent;Operation:TOperation);
begin
  inherited Notification(AComponent,Operation);
  if (Operation=opRemove) and (AComponent=FMemo) then FMemo:=nil;
end;
procedure TNativeMemoAutoScroll.Changed(Sender:TObject);
begin FDirty:=True;end;
procedure TNativeMemoAutoScroll.Update(Sender:TObject);
{$IFDEF WINDOWS}
var C:TControlCanvas;I,W,H,TextW,TextH,VSize,HSize:Integer;
  Style:PtrInt;V,Horz:Boolean;Info:TNativeScrollBarInfo;
{$ENDIF}
begin
  if not Assigned(FMemo) or not FMemo.IsVisible then Exit;
  {$IFDEF WINDOWS}
  if not FDirty and (FWidth=FMemo.Width) and (FHeight=FMemo.Height) and
    (FFontHeight=FMemo.Font.Height) and (FHandle=FMemo.Handle) then Exit;
  FDirty:=False;FWidth:=FMemo.Width;FHeight:=FMemo.Height;
  FFontHeight:=FMemo.Font.Height;FHandle:=FMemo.Handle;
  { Win32 maps ssAutoBoth to the same style as ssBoth. Toggle only the native
    bars, without recreating the edit window or replacing its scrolling. }
  Style:=GetWindowLongPtr(FMemo.Handle,GWL_STYLE);
  VSize:=GetSystemMetrics(SM_CXVSCROLL);HSize:=GetSystemMetrics(SM_CYHSCROLL);
  FillChar(Info,SizeOf(Info),0);Info.cbSize:=SizeOf(Info);
  if GetNativeScrollBarInfo(FMemo.Handle,OBJID_VSCROLL,Info) and (Info.rcScrollBar.Right>Info.rcScrollBar.Left) then
    VSize:=Info.rcScrollBar.Right-Info.rcScrollBar.Left;
  if GetNativeScrollBarInfo(FMemo.Handle,OBJID_HSCROLL,Info) and (Info.rcScrollBar.Bottom>Info.rcScrollBar.Top) then
    HSize:=Info.rcScrollBar.Bottom-Info.rcScrollBar.Top;
  W:=FMemo.ClientWidth;H:=FMemo.ClientHeight;
  if (Style and WS_VSCROLL)<>0 then Inc(W,VSize);
  if (Style and WS_HSCROLL)<>0 then Inc(H,HSize);
  C:=TControlCanvas.Create;
  try
    C.Control:=FMemo;C.Font.Assign(FMemo.Font);TextW:=0;
    for I:=0 to FMemo.Lines.Count-1 do
      TextW:=Max(TextW,C.TextWidth(StringReplace(FMemo.Lines[I],#9,'        ',[rfReplaceAll])));
    TextH:=Max(1,FMemo.Lines.Count)*C.TextHeight('Ag');
  finally C.Free;end;
  V:=False;Horz:=False;
  { Include the edit's small text margins and the space consumed by the
    opposite bar. Start with neither bar to avoid sticky visibility. }
  for I:=1 to 3 do begin
    Horz:=TextW+4>W-Ord(V)*VSize;
    V:=TextH+2>H-Ord(Horz)*HSize;
  end;
  if ((Style and WS_HSCROLL)<>0)<>Horz then ShowScrollBar(FMemo.Handle,SB_HORZ,Horz);
  if ((Style and WS_VSCROLL)<>0)<>V then ShowScrollBar(FMemo.Handle,SB_VERT,V);
  {$ENDIF}
end;
end.
