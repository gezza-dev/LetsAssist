unit LetsAssistTheme;

{$mode objfpc}{$H+}

interface

uses
  Graphics, Classes, StdCtrls, Controls;

const
  FIELD_CORNER_RADIUS = 3;
  FIELD_FOCUS_COLOR: TColor = $BD731F;

type
  TThemeComboBox = class(TComboBox)
  private
    FUpdatingMetrics: Boolean;
    procedure UpdateItemMetrics;
  protected
    procedure FontChanged(Sender: TObject); override;
    procedure InitializeWnd; override;
    procedure ChangeScale(Multiplier, Divider: Integer); override;
    procedure DoAutoAdjustLayout(const AMode: TLayoutAdjustmentPolicy;
      const AXProportion, AYProportion: Double); override;
  end;

{ The colours the application is painted in, in one place.

  A remote-assistance window is open for as long as somebody needs help, often
  in the evening and often beside the bright rectangle of somebody else's
  desktop. A sheet of white is the wrong thing to sit next to for an hour, and
  it was what this had.

  Dark, and deliberately not black: a very dark grey scatters far less light
  than white while keeping enough contrast for text, and it does not produce
  the halo that pure white text on pure black does. The text is likewise not
  pure white, for the same reason.

  One unit, so that the day this becomes a choice rather than a decision -
  a light scheme for a bright office, the system's own colours on a platform
  that has them - there is one place to change and nothing to hunt for.

  Standard buttons keep their LFM components and native input behavior;
  platform painters use the same blue/white palette. Settings scrollbars
  retain the platform thumb over a track matching the page. }

var
  { The window behind everything. }
  THEME_WINDOW: TColor = $1F1B18;
  { A page or a panel sitting on the window. Slightly lighter, so that an
    edge is visible without a line being drawn for it. }
  THEME_SURFACE: TColor = $2A2522;
  { The header and the status strip, which frame the page rather than being
    part of it. }
  THEME_CHROME: TColor = $171412;
  { Ordinary text. Not white: a lower contrast is easier to sit in front of,
    and this is still far above what is legible. }
  THEME_TEXT: TColor = $DCD8D4;
  { Text that is present but not the point - hints, explanations, the status
    line when it has nothing to say. }
  THEME_MUTED: TColor = $A09A94;
  { What can be clicked through: the copy link, and anything else that behaves
    like it. }
  THEME_LINK: TColor = $E0A868;
  { Where something is typed or read back. }
  THEME_FIELD: TColor = $332D29;
  { Resting outline for platform adapters drawing the shared text fields. }
  THEME_FIELD_BORDER: TColor = $514C4A;
  { The nine digits and the password, which are the two things on the home
    page a person actually reads off the screen. }
  THEME_PROMINENT: TColor = $F0ECE8;

{ Paints a control and everything under it. Applied after a page is built, so
  that a control added later is not left behind. }
procedure ApplyTheme(AControl: TObject);
{$IFDEF WINDOWS}procedure ApplyWindowsTitleBar(Form: TWinControl);{$ENDIF}
function SetApplicationTheme(Mode: Integer): Boolean;
function ApplicationThemeIsLight: Boolean;

implementation

uses
  {$IFDEF DARWIN}CocoaUtils,{$ENDIF}
  {$IFDEF WINDOWS}Windows, DwmApi, Registry, WindowsButtonStyle, WindowsComboStyle,
  WindowsTextHintStyle, WindowsFieldStyle,{$ENDIF} Types, SysUtils, ComCtrls,
  ExtCtrls,{$IFDEF LINUX}LinuxControlStyle,LinuxDesktopEnvironment,LinuxDesktopCommand,{$ENDIF}
  Forms;

procedure TThemeComboBox.UpdateItemMetrics;
var
  H: Integer;
  NativeBounds: TRect;
begin
  if FUpdatingMetrics or not HandleAllocated then Exit;
  FUpdatingMetrics := True;
  try
    Canvas.Font.Assign(Font);
    H := Canvas.TextHeight('Ag');
    H := H + (H div 4) + 4;
    if ItemHeight <> H then ItemHeight := H;
    { Reapply both native metrics even when the cached LCL item height is
      unchanged: a recreated handle can have a different selection height. }
    {$IFDEF WINDOWS}
    SendMessage(Handle, CB_SETITEMHEIGHT, WPARAM(-1), H);
    SendMessage(Handle, CB_SETITEMHEIGHT, 0, H);
    { CB_SETITEMHEIGHT can resize the native selected field without updating
      the LCL bounds used by sibling anchors. Publish its actual outer height
      so text anchored underneath starts below the visible control. }
    if GetWindowRect(Handle, NativeBounds) then
    begin
      H := NativeBounds.Bottom - NativeBounds.Top;
      Constraints.SetInterfaceConstraints(0, H, 0, H);
      Height := H;
    end;
    {$ENDIF}
    InvalidatePreferredSize;
    AdjustSize;
  finally
    FUpdatingMetrics := False;
  end;
end;

procedure TThemeComboBox.FontChanged(Sender: TObject);
begin
  inherited FontChanged(Sender);
  UpdateItemMetrics;
end;

procedure TThemeComboBox.InitializeWnd;
begin
  inherited InitializeWnd;
  UpdateItemMetrics;
end;

procedure TThemeComboBox.ChangeScale(Multiplier, Divider: Integer);
begin
  inherited ChangeScale(Multiplier, Divider);
  UpdateItemMetrics;
end;

procedure TThemeComboBox.DoAutoAdjustLayout(
  const AMode: TLayoutAdjustmentPolicy;
  const AXProportion, AYProportion: Double);
begin
  inherited DoAutoAdjustLayout(AMode, AXProportion, AYProportion);
  UpdateItemMetrics;
end;

var LightTheme: Boolean = False;
function ApplicationThemeIsLight: Boolean;
begin Result := LightTheme; end;
function SetApplicationTheme(Mode: Integer): Boolean;
var Light: Boolean; {$IFDEF LINUX}Scheme:string;{$ENDIF} {$IFDEF WINDOWS}R:TRegistry;{$ENDIF}
begin
  Light := Mode = 0;
  if Mode = 2 then
  begin
    {$IF defined(WINDOWS)}
    R := TRegistry.Create(KEY_READ);
    try
      R.RootKey := HKEY_CURRENT_USER;
      try
      if R.OpenKeyReadOnly('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize') and
        R.ValueExists('AppsUseLightTheme') then Light := R.ReadInteger('AppsUseLightTheme') <> 0;
      except Light := False; end;
    finally R.Free; end;
    {$ELSEIF defined(DARWIN)}
    Light:=not TCocoaThemeUtil.isDark;
    {$ELSE}
    Light:=ColorToRGB(clWindow)=$FFFFFF;
    {$IFDEF LINUX}
    if LinuxIsGnome then begin
      try
        Scheme:=Trim(RunDesktopCommand('/usr/bin/gsettings',
          ['get','org.gnome.desktop.interface','color-scheme'],500));
        if Scheme='''prefer-dark''' then Light:=False
        else if (Scheme='''prefer-light''') or (Scheme='''default''') then Light:=True;
      except { Preserve the Qt fallback if GNOME settings are unavailable. } end;
    end;
    {$ENDIF}
    {$ENDIF}
  end;
  Result := Light <> LightTheme; LightTheme := Light;
  if Light then
  begin
    THEME_WINDOW := $D8D8D8; THEME_SURFACE := $DEDEDE; THEME_CHROME := $484848;
    THEME_TEXT := $262626; THEME_MUTED := $595959; THEME_LINK := $8D5100;
    THEME_FIELD := $F6F6F6; THEME_FIELD_BORDER := $595959; THEME_PROMINENT := $151515;
  end
  else
  begin
    THEME_WINDOW := $1F1B18; THEME_SURFACE := $2A2522; THEME_CHROME := $171412;
    THEME_TEXT := $DCD8D4; THEME_MUTED := $A09A94; THEME_LINK := $E0A868;
    THEME_FIELD := $332D29; THEME_FIELD_BORDER := $514C4A; THEME_PROMINENT := $F0ECE8;
  end;
  {$IFDEF LINUX}
  if LinuxIsGnome then StyleLinuxWindowPalette(THEME_WINDOW,THEME_SURFACE,THEME_TEXT,THEME_FIELD_BORDER);
  {$ENDIF}
end;
{$IFDEF WINDOWS}
procedure ApplyWindowsTitleBar(Form: TWinControl);
const
  ImmersiveDarkMode = 20;
  LegacyImmersiveDarkMode = 19;
  CaptionColor = 35;
  TextColor = 36;
  DefaultColor = DWORD($FFFFFFFF);
var Dark: BOOL; CaptionRGB, TextRGB: DWORD; Wnd: HWND;
begin
  if (csDesigning in Form.ComponentState) or not Assigned(DwmSetWindowAttribute) then Exit;
  Wnd := Form.Handle;
  Dark := not LightTheme;
  if DwmSetWindowAttribute(Wnd, ImmersiveDarkMode, @Dark, SizeOf(Dark)) < 0 then
    DwmSetWindowAttribute(Wnd, LegacyImmersiveDarkMode, @Dark, SizeOf(Dark));
  if Dark then
  begin
    CaptionRGB := ColorToRGB(THEME_CHROME);
    TextRGB := ColorToRGB(THEME_TEXT);
  end else begin
    CaptionRGB := DefaultColor;
    TextRGB := DefaultColor;
  end;
  { Windows 11 accepts explicit caption colors even if the system theme differs.
    Windows 10 ignores these attributes and uses the immersive mode above. }
  DwmSetWindowAttribute(Wnd, CaptionColor, @CaptionRGB, SizeOf(CaptionRGB));
  DwmSetWindowAttribute(Wnd, TextColor, @TextRGB, SizeOf(TextRGB));
end;
{$ENDIF}

procedure ApplyTheme(AControl: TObject);
var Container: TWinControl; I: Integer; Name: string; Chrome: Boolean;
begin
  if not (AControl is TControl) then Exit;
  Name := TControl(AControl).Name;
  { Video, white viewer toolbar, LED and privilege banner have semantic colors. }
  if (Name = 'ToolbarPanel') or (Name = 'CollapseTabPanel') or
    (Name = 'ElevationBanner') or (Name = 'UpdateBanner') or
    (Name = 'QualityMonitorPanel') then Exit;
  Chrome := (Name = 'HeaderArea') or (Name = 'HeaderPanel') or
    (Name = 'StatusPanel') or (Name = 'SettingsIconArea') or (Name = 'ViewerStatusPanel');
  {$IFDEF WINDOWS}
  if AControl is TButton then StyleWindowsButton(TButton(AControl))
  else
  {$ENDIF}
  if AControl is TEdit then
  begin
    TEdit(AControl).Color := THEME_FIELD; TEdit(AControl).Font.Color := THEME_TEXT;
    {$IFDEF WINDOWS}StyleWindowsTextHint(TEdit(AControl),not LightTheme,THEME_MUTED);{$ENDIF}
  end
  else if AControl is TMemo then
  begin TMemo(AControl).Color := THEME_FIELD; TMemo(AControl).Font.Color := THEME_TEXT; end
  else if AControl is TListBox then
  begin
    TListBox(AControl).Color := THEME_SURFACE; TListBox(AControl).Font.Color := THEME_TEXT;
    {$IFDEF LINUX}
    if Name='SettingsMenu' then StyleLinuxMenuBackground(TListBox(AControl));
    {$ENDIF}
  end
  else if AControl is TComboBox then
  begin
    TComboBox(AControl).Color := THEME_FIELD; TComboBox(AControl).Font.Color := THEME_TEXT;
    {$IFDEF WINDOWS}StyleWindowsCombo(TComboBox(AControl), not LightTheme);{$ENDIF}
    {$IFDEF WINDOWS}StyleWindowsTextHint(TComboBox(AControl),not LightTheme,THEME_MUTED);{$ENDIF}
  end
  else if AControl is TTreeView then
  begin
    TTreeView(AControl).Options:=TTreeView(AControl).Options-[tvoThemedDraw];
    TTreeView(AControl).Color := THEME_FIELD; TTreeView(AControl).Font.Color := THEME_TEXT;
  end
  else if AControl is TListView then
  begin
    TListView(AControl).Color := THEME_FIELD; TListView(AControl).Font.Color := THEME_TEXT;
    { Custom-draw canvases survive a live theme change. Reset their base
      colours too, before the native table paints its background and cells. }
    TListView(AControl).Canvas.Brush.Color := THEME_FIELD;
    TListView(AControl).Canvas.Font.Assign(TListView(AControl).Font);
  end
  else if AControl is TRadioButton then TRadioButton(AControl).Font.Color := THEME_TEXT
  else if AControl is TCheckBox then TCheckBox(AControl).Font.Color := THEME_TEXT
  else if AControl is TLabel then
  begin
    TLabel(AControl).Font.Color := THEME_TEXT;
    if (Name = 'CopyDetailsLabel') or (Name = 'NetBirdDashboardLabel') or
      (Name = 'NetBirdCredentialLink') then
      TLabel(AControl).Font.Color := THEME_LINK;
    if (Name = 'StatusLabel') or (Name = 'ViewerStatusLabel') then TLabel(AControl).Font.Color := $DCD8D4;
  end
  else if AControl is TScrollBox then
  begin TScrollBox(AControl).Color := THEME_SURFACE; TScrollBox(AControl).ParentColor := False; end
  else if AControl is TPanel then
  begin
    TPanel(AControl).Color := THEME_SURFACE;
    if Chrome then TPanel(AControl).Color := THEME_CHROME
    else if Name = 'PanelVideo' then TPanel(AControl).Color := clBlack
    else if (Pos('Field', Name) > 0) then TPanel(AControl).Color := THEME_FIELD
    else if Pos('Section', Name) = 1 then
    begin
      if LightTheme then TPanel(AControl).Color := $EEEEEE else TPanel(AControl).Color := $332D29;
    end;
    TPanel(AControl).Font.Color := THEME_TEXT;
    if Chrome then TPanel(AControl).Font.Color := $DCD8D4;
    TPanel(AControl).ParentColor := False;
  end
  else if AControl is TCustomForm then
  begin
    TCustomForm(AControl).Color := THEME_WINDOW;
    TCustomForm(AControl).Font.Color := THEME_TEXT;
    {$IFDEF WINDOWS}ApplyWindowsTitleBar(TCustomForm(AControl));{$ENDIF}
  end;
  if AControl is TWinControl then
  begin
    {$IFDEF WINDOWS}
    if (AControl is TEdit) or (AControl is TMemo) or (AControl is TComboBox) then
      StyleWindowsField(TWinControl(AControl));
    {$ENDIF}
    {$IFDEF LINUX}
    StyleLinuxTextFields(THEME_FIELD,THEME_TEXT,THEME_FIELD_BORDER);
    {$ENDIF}
    Container := TWinControl(AControl);
    for I := 0 to Container.ControlCount - 1 do ApplyTheme(Container.Controls[I]);
  end;
  TControl(AControl).Invalidate;
end;
initialization
  {$IFDEF WINDOWS}InitDwmLibrary;{$ENDIF}
  Classes.RegisterClass(TThemeComboBox);
end.
