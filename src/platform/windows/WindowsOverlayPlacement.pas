unit WindowsOverlayPlacement;

{$mode objfpc}{$H+}

interface

uses Windows;

{ Compare with Windows, not a cached belief: display changes or another window
  can hide/move/demote an overlay. Preserve topmost order on visible idle updates. }
function ShowOverlayAt(AWindow: HWND; AX, AY, AWidth, AHeight: Integer): Boolean;
{ Explorer can raise the taskbar after an overlay was shown (for example when
  the main window minimizes). True only when a visible overlapping taskbar was
  actually above the overlay and its order was successfully corrected. }
function RaiseOverlayAboveTaskbar(AWindow: HWND): Boolean;

implementation

uses SysUtils;

function RaiseOverlayAboveTaskbar(AWindow: HWND): Boolean;
var Bounds,OtherBounds,Overlap:TRect;Other:HWND;ClassName:array[0..127]of Char;
begin
  Result:=False;
  if (AWindow=0) or not IsWindowVisible(AWindow) or
    not GetWindowRect(AWindow,Bounds) then Exit;
  Other:=GetWindow(AWindow,GW_HWNDPREV);
  while Other<>0 do begin
    if IsWindowVisible(Other) and
      (GetClassName(Other,@ClassName[0],Length(ClassName))>0) and
      ((StrComp(@ClassName[0],'Shell_TrayWnd')=0) or
       (StrComp(@ClassName[0],'Shell_SecondaryTrayWnd')=0)) and
      GetWindowRect(Other,OtherBounds) and IntersectRect(Overlap,Bounds,OtherBounds) then begin
      Result:=SetWindowPos(AWindow,HWND_TOPMOST,0,0,0,0,
        SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE or SWP_NOOWNERZORDER);
      Exit;
    end;
    Other:=GetWindow(Other,GW_HWNDPREV);
  end;
end;

function ShowOverlayAt(AWindow: HWND; AX, AY, AWidth, AHeight: Integer): Boolean;
var
  Bounds: TRect;
  Flags: UINT;
begin
  Result := False;
  if (AWindow = 0) or (AWidth <= 0) or (AHeight <= 0) or
    not GetWindowRect(AWindow, Bounds) then Exit;
  Flags := SWP_NOACTIVATE or SWP_NOOWNERZORDER;
  if (Bounds.Left = AX) and (Bounds.Top = AY) then
    Flags := Flags or SWP_NOMOVE;
  if (Bounds.Right - Bounds.Left = AWidth) and
    (Bounds.Bottom - Bounds.Top = AHeight) then
    Flags := Flags or SWP_NOSIZE;
  { A hidden topmost window can be behind the taskbar. Raise it on first show
    (and after hiding), while leaving the z-order untouched on idle updates. }
  if IsWindowVisible(AWindow) and
    (GetWindowLongPtr(AWindow, GWL_EXSTYLE) and WS_EX_TOPMOST <> 0) then
    Flags := Flags or SWP_NOZORDER;
  if not IsWindowVisible(AWindow) then Flags := Flags or SWP_SHOWWINDOW;
  if Flags = (SWP_NOACTIVATE or SWP_NOOWNERZORDER or SWP_NOMOVE or
    SWP_NOSIZE or SWP_NOZORDER) then Exit(True);
  Result := SetWindowPos(AWindow, HWND_TOPMOST, AX, AY, AWidth, AHeight, Flags);
end;

end.
