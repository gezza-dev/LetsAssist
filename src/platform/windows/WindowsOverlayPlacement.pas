unit WindowsOverlayPlacement;

{$mode objfpc}{$H+}

interface

uses Windows;

{ Compare with Windows, not a cached belief: display changes or another window
  can hide/move/demote an overlay. Leave its order among topmost windows alone. }
function ShowOverlayAt(AWindow: HWND; AX, AY, AWidth, AHeight: Integer): Boolean;

implementation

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
  if GetWindowLongPtr(AWindow, GWL_EXSTYLE) and WS_EX_TOPMOST <> 0 then
    Flags := Flags or SWP_NOZORDER;
  if not IsWindowVisible(AWindow) then Flags := Flags or SWP_SHOWWINDOW;
  if Flags = (SWP_NOACTIVATE or SWP_NOOWNERZORDER or SWP_NOMOVE or
    SWP_NOSIZE or SWP_NOZORDER) then Exit(True);
  Result := SetWindowPos(AWindow, HWND_TOPMOST, AX, AY, AWidth, AHeight, Flags);
end;

end.
