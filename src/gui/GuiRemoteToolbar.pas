unit GuiRemoteToolbar;
{$mode objfpc}{$H+}
interface
uses ExtCtrls, ComCtrls, Buttons;

procedure LayoutRemoteToolbar(VideoPanel, Overlay, CollapseTab: TPanel;
  Toolbar: TToolBar; FullScreen, Files, Actions, Display, Disconnect: TToolButton;
  Expanded: Boolean);
procedure SetRemoteToolbarExpanded(Overlay: TPanel; Tab: TSpeedButton;
  Expanded: Boolean);

implementation
uses Math, LetsAssistStrings;

procedure LayoutRemoteToolbar(VideoPanel, Overlay, CollapseTab: TPanel;
  Toolbar: TToolBar; FullScreen, Files, Actions, Display, Disconnect: TToolButton;
  Expanded: Boolean);
var CellWidth, Columns, Rows: Integer;
begin
  { Original Windows layout, in LCL logical units on both widgetsets. }
  CellWidth := Max(Toolbar.ButtonWidth, Actions.Width);
  Columns := EnsureRange((VideoPanel.ClientWidth - 4) div Max(1, CellWidth), 1, 5);
  Rows := (5 + Columns - 1) div Columns;
  Toolbar.DisableAlign;
  Toolbar.BeginUpdate;
  try
    { Restore the logical order before LCL wraps tools after a resize/DPI change. }
    FullScreen.SetBounds(0, 0, Toolbar.ButtonWidth, Toolbar.ButtonHeight);
    Files.SetBounds(CellWidth, 0, Toolbar.ButtonWidth, Toolbar.ButtonHeight);
    Actions.SetBounds(CellWidth * 2, 0, Actions.Width, Toolbar.ButtonHeight);
    Display.SetBounds(CellWidth * 3, 0, Toolbar.ButtonWidth, Toolbar.ButtonHeight);
    Disconnect.SetBounds(CellWidth * 4, 0, Toolbar.ButtonWidth, Toolbar.ButtonHeight);
    Overlay.Width := Min(VideoPanel.ClientWidth, Columns * CellWidth + 4);
    Overlay.Height := Rows * Toolbar.ButtonHeight + 2;
  finally
    Toolbar.EndUpdate;
    Toolbar.EnableAlign;
  end;
  Overlay.Left := (VideoPanel.Width - Overlay.Width) div 2;
  Overlay.Top := 0;
  CollapseTab.Left := (VideoPanel.Width - CollapseTab.Width) div 2;
  if Expanded then CollapseTab.Top := Overlay.Height
  else CollapseTab.Top := 0;
end;

procedure SetRemoteToolbarExpanded(Overlay: TPanel; Tab: TSpeedButton;
  Expanded: Boolean);
begin
  if Assigned(Overlay) then Overlay.Visible := Expanded;
  if not Assigned(Tab) then Exit;
  if Expanded then begin
    Tab.Caption := '▴';
    Tab.Hint := StrViewerHideBar;
  end else begin
    Tab.Caption := '▾';
    Tab.Hint := StrViewerShowBar;
  end;
end;
end.
