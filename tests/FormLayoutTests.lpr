program FormLayoutTests;

{$mode objfpc}{$H+}
{$IFDEF WINDOWS}{$R FormLayoutTests.rc}{$ENDIF}

{ Do the controls fit inside the windows they belong to?

  Nothing checked this, and twice in one day something did not fit. The
  settings button was placed past the right edge of the header and was
  unreachable for sixteen versions; the settings pages spilled out of their
  own window and the lower half could not be seen. Both were found by a person
  looking at the screen, which is the slowest and least reliable way to find
  them.

  This walks the real forms and asks of every control whether it lies within
  its parent. It is not a check of how anything looks - taste is not testable -
  but of the one thing that is never acceptable: a control a person cannot
  reach. }

uses
  Interfaces,
  Classes, Types,
  Controls,
  Forms,
  ExtCtrls,
  DiagnosticsForm,
  CenteredEditField,
  CenteredComboField,
  LetsAssistStrings,
  LetsAssistTheme,
  Graphics,
  StdCtrls,
  Windows,
  WindowsNetBirdSettings,
  PasswordPromptForm,
  RemoteSessionForm,
  SettingsPanel,
  ShellMetrics,
  SysUtils;

var
  Failures: TStringList;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function Describe(AControl: TControl): string;
begin
  Result := AControl.ClassName;
  if AControl.Name <> '' then
    Result := Result + ' "' + AControl.Name + '"'
  else if AControl is TWinControl then
    Result := Result + ' (unnamed)'
  else
    Result := Result + ' "' + AControl.Caption + '"';
end;

function Overlaps(ALeft, ARight: TControl): Boolean;
begin
  Result := (ALeft.Left < ARight.Left + ARight.Width) and
    (ARight.Left < ALeft.Left + ALeft.Width) and
    (ALeft.Top < ARight.Top + ARight.Height) and
    (ARight.Top < ALeft.Top + ALeft.Height);
end;

{ Two controls placed by hand must not sit on top of each other.

  Bounds alone were not enough: the settings page had every control inside the
  window and the explanations printed straight through the fields underneath
  them, because a wrapping label was taller than the code that placed the next
  control believed. Aligned controls are skipped - tiling is what alignment is
  for, and it does not overlap. }
procedure CheckNoOverlap(AParent: TWinControl; const AWhere: string);
var
  First: TControl;
  Outer: Integer;
  Inner: Integer;
  Second: TControl;
begin
  for Outer := 0 to AParent.ControlCount - 1 do
  begin
    First := AParent.Controls[Outer];
    if (not First.Visible) or (First.Align <> alNone) then
      Continue;
    for Inner := Outer + 1 to AParent.ControlCount - 1 do
    begin
      Second := AParent.Controls[Inner];
      if (not Second.Visible) or (Second.Align <> alNone) then
        Continue;
      if Overlaps(First, Second) then
        Failures.Add(Format('%s: %s overlaps %s',
          [AWhere, Describe(First), Describe(Second)]));
    end;
  end;
end;

{ A control must lie inside its parent's client area. A scrolling parent is
  allowed to hold more than it can show - that is what scrolling is for - so
  only the horizontal fit is required there, and the vertical extent is
  reported as reachable by scrolling rather than as a fault. }
procedure CheckWithin(AParent: TWinControl; const AWhere: string);
var
  Child: TControl;
  Index: Integer;
  Scrolls: Boolean;
begin
  Scrolls := AParent is TScrollingWinControl;
  for Index := 0 to AParent.ControlCount - 1 do
  begin
    Child := AParent.Controls[Index];
    if not Child.Visible then
      Continue;
    if Child.Left < 0 then
      Failures.Add(Format('%s: %s starts %d pixels left of %s',
        [AWhere, Describe(Child), -Child.Left, Describe(AParent)]));
    if Child.Top < 0 then
      Failures.Add(Format('%s: %s starts %d pixels above %s',
        [AWhere, Describe(Child), -Child.Top, Describe(AParent)]));
    if Child.Left + Child.Width > AParent.ClientWidth then
      Failures.Add(Format('%s: %s ends %d pixels past the right edge of %s ' +
        '(%d wide)', [AWhere, Describe(Child),
        Child.Left + Child.Width - AParent.ClientWidth, Describe(AParent),
        AParent.ClientWidth]));
    if (not Scrolls) and (Child.Top + Child.Height > AParent.ClientHeight) then
      Failures.Add(Format('%s: %s ends %d pixels below the bottom of %s ' +
        '(%d tall)', [AWhere, Describe(Child),
        Child.Top + Child.Height - AParent.ClientHeight, Describe(AParent),
        AParent.ClientHeight]));
    if Child is TWinControl then
      CheckWithin(TWinControl(Child), AWhere);
  end;
  CheckNoOverlap(AParent, AWhere);
end;

var
  CheckedPages: Integer;

procedure CheckPage(APage: TWinControl);
begin
  Inc(CheckedPages);
  { Shown before it is measured, for the same reason the window is: a page
    that has never been on screen has never been laid out, and the page a
    person is not currently looking at is exactly where a control goes
    unnoticed. }
  APage.Visible := True;
  Application.ProcessMessages;
  CheckWithin(APage, 'settings page ' + IntToStr(CheckedPages));
end;

{ Shown before it is measured.

  A form that has never been on screen has not been laid out: an aligned child
  still reports whatever size it was created with, and checking that tells you
  nothing except that alignment has not run yet. The first version of this
  test measured a scroll box as 150 pixels wide and reported every control on
  it as overflowing, which is the sort of noise that gets a test switched off.

  Shown off to one side, so a suite run does not throw windows in front of
  whoever is at the machine. }
procedure Realise(AForm: TForm);
begin
  AForm.Position := poDesigned;
  AForm.Left := -32000;
  AForm.Top := -32000;
  AForm.Show;
  Application.ProcessMessages;
end;

procedure CheckCenteredText(Field: TCenteredEditField);
var
  Bounds: TRect;
  Origin: TPoint;
  DC: HDC;
  OldFont: HGDIOBJ;
  Metrics: TTextMetric;
  HintSize: TSize;
  Position: LRESULT;
  Above, Below: Integer;
begin
  Check(GetWindowRect(Field.Handle, Bounds), 'Cannot measure field frame');
  DC := GetDC(Field.Edit.Handle);
  try
    OldFont := SelectObject(DC, SendMessage(Field.Edit.Handle, WM_GETFONT, 0, 0));
    try
      Check(GetTextMetrics(DC, Metrics), 'Cannot measure edit font');
      Check(GetTextExtentPoint32(DC, PChar(Field.Edit.TextHint),
        Length(Field.Edit.TextHint), HintSize), 'Cannot measure Remote ID hint');
      Check(HintSize.cx <= Field.Edit.ClientWidth,
        'Larger field font clips the Remote ID hint');
    finally SelectObject(DC, OldFont); end;
  finally ReleaseDC(Field.Edit.Handle, DC); end;
  Position := SendMessage(Field.Edit.Handle, EM_POSFROMCHAR, 0, 0);
  Check(Position <> -1, 'Native edit did not return a character position');
  Origin.X := 0;
  Origin.Y := SmallInt((Position shr 16) and $FFFF);
  Origin := Field.Edit.ClientToScreen(Origin);
  Above := Origin.Y - Bounds.Top;
  Below := Bounds.Bottom - Origin.Y - Metrics.tmHeight;
  Check((Above >= 0) and (Below >= 0) and (Abs(Above - Below) <= 2),
    Format('Text not vertically centered: top %d, bottom %d', [Above, Below]));
  Check((GetWindowLongPtr(Field.Edit.Handle, GWL_STYLE) and ES_MULTILINE) = 0,
    'Centered field changed to multiline input');
end;

function NativeTextHeight(Edit: TEdit): Integer;
var DC: HDC; OldFont: HGDIOBJ; Metrics: TTextMetric;
begin
  DC := GetDC(Edit.Handle);
  try
    OldFont := SelectObject(DC, SendMessage(Edit.Handle, WM_GETFONT, 0, 0));
    try
      Check(GetTextMetrics(DC, Metrics), 'Cannot measure startup edit font');
      Result := Metrics.tmHeight;
    finally SelectObject(DC, OldFont); end;
  finally ReleaseDC(Edit.Handle, DC); end;
end;

{ The settings are a panel in the main window, and the main window cannot be
  built here: creating it starts MsQuic, opens the listening port and goes off
  to the rendezvous. So the panel is given a host of exactly the size the shell
  gives it - the space between the header and the status bar - which is the
  measurement that decides whether its controls fit. }
function HostForSettings(out APanel: TLetsAssistSettingsPanel): TForm;
begin
  Result := TForm.CreateNew(nil);
  Result.ClientWidth := SHELL_WIDTH;
  Result.ClientHeight := SHELL_CONTENT_HEIGHT;
  APanel := TLetsAssistSettingsPanel.Create(Result);
  APanel.Parent := Result;
  APanel.Align := alClient;
end;

procedure Run;
var
  Host: TForm;
  Prompt: TPasswordPromptForm;
  Remote: TRemoteSessionForm;
  Settings: TLetsAssistSettingsPanel;
  Combo: TThemeComboBox;
  RecentField: TCenteredComboField;
  ComboRect: TRect;
  ComboOrigin: TPoint;
  ComboInfo: TComboBoxInfo;
  InnerEditRect, TextRect: TRect;
  TextOrigin: TPoint;
  ComboImage: Graphics.TBitmap;

  ComboDC: HDC;
  NetworkCombo: TComboBox;
  ListeningPortEdit: TEdit;
  SavePortButton: TButton;
  PreviousPortText: string;
  MethodDescription: TLabel;
  NativeComboBounds: TRect;
  NativeLogBounds: TRect;
  DescriptionPosition: TPoint;
  LogWindow: TLetsAssistDiagnosticsForm;
  LogMemo: TMemo;
  GeneralCombo: TThemeComboBox;
  AutoAccept: TCheckBox;
  ReferenceEdit, PasswordEdit: TEdit;
  PreviousPPI, TargetPPI: Integer;
  Field, PromptField: TCenteredEditField;
  FontHeight, SelectedHeight, RowHeight, I: Integer;
begin
  Application.Initialize;
  Failures := TStringList.Create;
  try
    Host := TForm.CreateNew(nil);
    try
      Host.ClientWidth := 640; Host.ClientHeight := 160;
      Field := TCenteredEditField.Create(Host); Field.Parent := Host;
      Field.SetBounds(8, 8, 280, SHELL_ENTRY_HEIGHT);
      RecentField := TCenteredComboField.Create(Host); RecentField.Parent := Host;
      RecentField.SetBounds(304, 8, 280, SHELL_ENTRY_HEIGHT);
      RecentField.Combo.Items.Add('123456789');
      RecentField.Combo.Text := '[2001:db8::1]:45820';
      ApplyTheme(Host);
      Host.Show;
      Application.ProcessMessages;
      PreviousPPI := 96;
      for I := 0 to 3 do
      begin
        case I of 0: TargetPPI:=96; 1: TargetPPI:=144; 2: TargetPPI:=288; else TargetPPI:=96; end;
        Host.AutoAdjustLayout(lapAutoAdjustForDPI, PreviousPPI, TargetPPI,
          Host.Width, MulDiv(Host.Width, TargetPPI, PreviousPPI));
        PreviousPPI := TargetPPI;
        RecentField.Combo.HandleNeeded;
        Application.ProcessMessages;
        WriteLn(Format('Recent combo DPI %d: field %d, top %d, height %d, font %d', [TargetPPI, RecentField.ClientHeight, RecentField.Combo.Top, RecentField.Combo.Height, RecentField.Combo.Font.Height]));
        Check(RecentField.Combo.Style=csDropDown, 'Recent targets must remain editable');
        Check(RecentField.Combo.Text='[2001:db8::1]:45820', 'DPI changed manually entered target');
        Check(RecentField.Combo.Font.Height=Field.Edit.Font.Height, 'Recent target font differs from home fields');
        Check((RecentField.Combo.Top=0) and (RecentField.Combo.Left=0) and
          (RecentField.Combo.Height=RecentField.ClientHeight) and
          (RecentField.Combo.Width=RecentField.ClientWidth), 'Combo must fill its frame');
        Check(GetWindowRect(RecentField.Combo.Handle, ComboRect), 'Missing native combo');
        ComboOrigin := RecentField.ClientToScreen(Types.Point(0, 0));
        WriteLn(Format('Native %d,%d %dx%d expected %d,%d %dx%d', [ComboRect.Left, ComboRect.Top, ComboRect.Right-ComboRect.Left, ComboRect.Bottom-ComboRect.Top, ComboOrigin.X, ComboOrigin.Y, RecentField.ClientWidth, RecentField.ClientHeight]));
        Check((ComboRect.Left=ComboOrigin.X) and (ComboRect.Top=ComboOrigin.Y) and
          (ComboRect.Right-ComboRect.Left=RecentField.ClientWidth) and
          (ComboRect.Bottom-ComboRect.Top=RecentField.ClientHeight),
          'Native combo must match all four frame edges');
        FillChar(ComboInfo, SizeOf(ComboInfo), 0);
        ComboInfo.cbSize := SizeOf(ComboInfo);
        Check(GetComboBoxInfo(RecentField.Combo.Handle, @ComboInfo), 'Missing combo edit');
        Check(GetWindowRect(ComboInfo.hwndItem, InnerEditRect), 'Missing edit bounds');
        SendMessage(ComboInfo.hwndItem, EM_GETRECT, 0, LPARAM(@TextRect));
        TextOrigin := Types.Point(0, 0);
        Windows.ClientToScreen(ComboInfo.hwndItem, TextOrigin);
        WriteLn(Format('Combo edit: top=%d height=%d text top=%d bottom=%d',
          [InnerEditRect.Top-ComboRect.Top, InnerEditRect.Bottom-InnerEditRect.Top,
           TextOrigin.Y+TextRect.Top-ComboRect.Top, TextOrigin.Y+TextRect.Bottom-ComboRect.Top]));
        Check(Abs(InnerEditRect.Top+InnerEditRect.Bottom-ComboRect.Top-ComboRect.Bottom)<=1,
          'Embedded edit is not vertically centered');
        Check(Abs(2*TextOrigin.Y+TextRect.Top+TextRect.Bottom-ComboRect.Top-ComboRect.Bottom)<=2,
          'Combo text area is not vertically centered');
        Check(SendMessage(RecentField.Combo.Handle, CB_GETITEMHEIGHT, 0, 0)>=Abs(RecentField.Combo.Font.Height),
          'Recent target dropdown rows clip the font');
        RecentField.Combo.SetFocus;
        RecentField.Combo.DroppedDown := True;
        Application.ProcessMessages;
        RecentField.Combo.DroppedDown := False;
        RecentField.Combo.Repaint;
        Application.ProcessMessages;
        ComboImage := Graphics.TBitmap.Create;

        try
          ComboImage.SetSize(RecentField.ClientWidth, RecentField.ClientHeight);
          ComboImage.PixelFormat := pf24bit;
          ComboDC := GetDC(RecentField.Combo.Handle);
          try
            BitBlt(ComboImage.Canvas.Handle, 0, 0, ComboImage.Width, ComboImage.Height,
              ComboDC, 0, 0, SRCCOPY);
          finally ReleaseDC(RecentField.Combo.Handle, ComboDC); end;
          WriteLn(Format('Item bounds %d,%d,%d,%d; colors top %x field %x', [ComboInfo.rcItem.Left,ComboInfo.rcItem.Top,ComboInfo.rcItem.Right,ComboInfo.rcItem.Bottom,ColorToRGB(ComboImage.Canvas.Pixels[ComboImage.Width div 2, ComboInfo.rcItem.Left+1]), ColorToRGB(THEME_FIELD)]));
          Check(ColorToRGB(ComboImage.Canvas.Pixels[ComboImage.Width div 2, ComboInfo.rcItem.Left+1])=
            ColorToRGB(THEME_FIELD), 'White band above combo text');
          Check(ColorToRGB(ComboImage.Canvas.Pixels[ComboImage.Width div 2, ComboImage.Height-ComboInfo.rcItem.Left-2])=
            ColorToRGB(THEME_FIELD), 'White band below combo text');
        finally ComboImage.Free; end;
      end;
    finally Host.Free; end;
    { Reproduce 0.3.205's construction order in a parent whose font DPI is
      already high before either field is created. }
    for I := 0 to 2 do
    begin
      Host := TForm.CreateNew(nil);
      try
        case I of
          0: TargetPPI := 96;
          1: TargetPPI := 144;
        else TargetPPI := 288;
        end;
        Host.Font.PixelsPerInch := TargetPPI;
        ReferenceEdit := TEdit.Create(Host);
        ReferenceEdit.Parent := Host;
        ReferenceEdit.AutoSize := False;
        ReferenceEdit.Font.Height := SHELL_ENTRY_FONT_HEIGHT;
        Field := TCenteredEditField.Create(Host);
        Field.Parent := Host;
        RecentField := TCenteredComboField.Create(Host);
        RecentField.Parent := Host;
        ApplyTheme(Host);
        Check((RecentField.Combo.Font.PixelsPerInch=ReferenceEdit.Font.PixelsPerInch) and
          (RecentField.Combo.Font.Height=ReferenceEdit.Font.Height),
          'Recent target startup font differs from the original home font');
        Check((Field.Edit.Font.PixelsPerInch = ReferenceEdit.Font.PixelsPerInch) and
          (Field.Edit.Font.Height = ReferenceEdit.Font.Height),
          Format('Startup font differs from 0.3.205 at %d PPI: old %d/%d, new %d/%d',
            [TargetPPI, ReferenceEdit.Font.Height, ReferenceEdit.Font.PixelsPerInch,
             Field.Edit.Font.Height, Field.Edit.Font.PixelsPerInch]));
        Realise(Host);
        Check(NativeTextHeight(Field.Edit) = NativeTextHeight(ReferenceEdit),
          'Native startup text height differs from the 0.3.205 reference');
        WriteLn(Format('Startup font matches 0.3.205 at %d font PPI: OK', [TargetPPI]));
      finally Host.Free; end;
    end;
    Host := TForm.CreateNew(nil);
    try
      Field := TCenteredEditField.Create(Host);
      Field.Parent := Host;
      Field.Edit.Text := '123456789';
      Field.Edit.TextHint := StrRemoteIdHint;
      ApplyTheme(Host);
      Realise(Host);
      Check(Abs(Field.Edit.Font.Height) >= Abs(CENTERED_FIELD_FONT_HEIGHT),
        'Home field lost its larger font during theme setup');
      PreviousPPI := 96;
      for I := 0 to 3 do
      begin
        case I of
          0: TargetPPI := 96;
          1: TargetPPI := 144;
          2: TargetPPI := 288;
        else TargetPPI := 144;
        end;
        Host.AutoAdjustLayout(lapAutoAdjustForDPI, PreviousPPI, TargetPPI,
          Host.Width, MulDiv(Host.Width, TargetPPI, PreviousPPI));
        PreviousPPI := TargetPPI;
        Application.ProcessMessages;
        WriteLn(Format('Centered field at %d PPI: frame=%d font=%d inner=%d',
          [TargetPPI, Field.Height, Field.Edit.Font.Height, Field.Edit.Height]));
        Check(Abs(Field.Edit.Font.Height) >=
          MulDiv(Abs(CENTERED_FIELD_FONT_HEIGHT), TargetPPI, 96) - 1,
          'Home field font did not grow with DPI');
        CheckCenteredText(Field);
        Field.Edit.ReadOnly := True;
        CheckCenteredText(Field);
        Field.Edit.ReadOnly := False;
        Check(Field.Edit.Text = '123456789', 'DPI layout changed field contents');
      end;
    finally Host.Free; end;
    { Query the actual native selected field and popup row, not only the
      outer control bounds. Repeated font changes exercise DPI-sized text
      at 150%, 300%, then back down, including handle recreation. }
    Host := TForm.CreateNew(nil);
    try
      Combo := TThemeComboBox.Create(Host);
      Combo.Parent := Host;
      Combo.Style := csDropDownList;
      Combo.Items.Add('Personal access token');
      Combo.ItemIndex := 0;
      ApplyTheme(Combo);
      Realise(Host);
      for I := 0 to 2 do
      begin
        if I = 1 then Combo.Font.Height := -45 else Combo.Font.Height := -23;
        Application.ProcessMessages;
        Combo.Canvas.Font.Assign(Combo.Font);
        FontHeight := Combo.Canvas.TextHeight('Ag');
        SelectedHeight := SendMessage(Combo.Handle, CB_GETITEMHEIGHT, WPARAM(-1), 0);
        RowHeight := SendMessage(Combo.Handle, CB_GETITEMHEIGHT, 0, 0);
        Check((SelectedHeight >= FontHeight) and (RowHeight >= FontHeight),
          Format('DPI combo clips its font: text %d, field %d, row %d',
            [FontHeight, SelectedHeight, RowHeight]));
        Check(Combo.ItemIndex = 0, 'DPI combo lost selection after font change');
      end;
    finally Host.Free; end;
    Host := HostForSettings(Settings);
    try
      GeneralCombo := TThemeComboBox.Create(Host);
      GeneralCombo.Style := csDropDownList;
      GeneralCombo.Items.Add('Quality');
      Settings.AdoptOnGeneralPage(GeneralCombo, StrVideoProfileCaption);
      AutoAccept := TCheckBox.Create(Host);
      Settings.AdoptCheckOnGeneralPage(AutoAccept, StrTestModeCaption);
      Realise(Host);
      Settings.Visible := True;
      ListeningPortEdit := TEdit(Settings.FindComponent('ListeningPortEdit'));
      SavePortButton := TButton(Settings.FindComponent('SaveListeningPortButton'));
      Check(Assigned(ListeningPortEdit) and Assigned(SavePortButton), 'Listening port settings are missing');
      Check(ListeningPortEdit.Visible and not ListeningPortEdit.ReadOnly,
        'Listening port must be visible and editable');
      PreviousPortText := ListeningPortEdit.Text;
      ListeningPortEdit.Text := '0';
      SavePortButton.Click;
      Check(ListeningPortEdit.Text = '0', 'Invalid port must stay available for correction');
      ListeningPortEdit.Text := PreviousPortText;
      NetworkCombo := nil;
      for I := 0 to Settings.ComponentCount - 1 do
        if Settings.Components[I] is TComboBox then
          NetworkCombo := TComboBox(Settings.Components[I]);
      Check(Assigned(NetworkCombo), 'Network method selector is missing');
      MethodDescription := nil;
      for I := 0 to Settings.ComponentCount - 1 do
        if (Settings.Components[I] is TLabel) and
          (TLabel(Settings.Components[I]).AnchorSideTop.Control = NetworkCombo) then
          MethodDescription := TLabel(Settings.Components[I]);
      Check(Assigned(MethodDescription), 'Network method description is missing');
      Check((NetworkCombo.Items[0] = 'Personal Access Token') and
        (Settings.CurrentSettings.Preferred = ncPersonalAccessToken),
        'New Network settings must default to Personal Access Token');
      NetworkCombo.ItemIndex := 1;
      NetworkCombo.OnChange(NetworkCombo);
      Check(Settings.CurrentSettings.Preferred = ncSetupKey,
        'Second Network choice does not select the setup key');
      NetworkCombo.ItemIndex := 0;
      NetworkCombo.OnChange(NetworkCombo);
      { With the longest thing it ever says in it. The status line is empty
        while nothing has happened, and an empty label is one pixel tall: a
        message that wraps would be measured as fitting whatever it collides
        with. }
      Settings.ReportStatus(StrSavedNoCredential);
      Application.ProcessMessages;
      CheckedPages := 0;
      Settings.EachPage(@CheckPage);
      Check(CheckedPages = 3, 'The settings panel did not offer its pages');
      CheckWithin(Host, 'settings page');
      Check(AutoAccept.Top - (GeneralCombo.Top + GeneralCombo.Height) >= 28,
        'Automatic acceptance checkbox is too close to the quality selector');
      { Exercise the actual Network selector, including LCL DPI layout rather
        than only font changes on a standalone combo. }
      PreviousPPI := 96;
      for I := 0 to 2 do
      begin
        if I = 1 then TargetPPI := 288 else TargetPPI := 144;
        Host.AutoAdjustLayout(lapAutoAdjustForDPI, PreviousPPI, TargetPPI,
          Host.Width, MulDiv(Host.Width, TargetPPI, PreviousPPI));
        PreviousPPI := TargetPPI;
        Application.ProcessMessages;
        NetworkCombo.Canvas.Font.Assign(NetworkCombo.Font);
        Settings.EachPage(@CheckPage);
        FontHeight := NetworkCombo.Canvas.TextHeight('Ag');
        SelectedHeight := SendMessage(NetworkCombo.Handle, CB_GETITEMHEIGHT, WPARAM(-1), 0);
        RowHeight := SendMessage(NetworkCombo.Handle, CB_GETITEMHEIGHT, 0, 0);
        Check((SelectedHeight >= FontHeight) and (RowHeight >= FontHeight),
          'Actual Network selector clips its text after DPI layout');
        Check(NetworkCombo.ItemIndex = 0, 'DPI layout changed Network authentication');
        Check(GetWindowRect(NetworkCombo.Handle, NativeComboBounds),
          'Cannot measure native Network combo bounds');
        DescriptionPosition.X := MethodDescription.Left;
        DescriptionPosition.Y := MethodDescription.Top;
        DescriptionPosition := MethodDescription.Parent.ClientToScreen(DescriptionPosition);
        Check(DescriptionPosition.Y >= NativeComboBounds.Bottom +
          MethodDescription.BorderSpacing.Top,
          Format('Network description overlaps native combo: text top %d, bottom %d, gap %d, LCL top %d height %d description top %d',
            [DescriptionPosition.Y, NativeComboBounds.Bottom,
             MethodDescription.BorderSpacing.Top, NetworkCombo.Top,
             NetworkCombo.Height, MethodDescription.Top]));
      end;
      Host.Hide;
    finally
      Host.Free;
    end;

    LogWindow := TLetsAssistDiagnosticsForm.CreateNew(nil);
    try
      LogMemo := TMemo.Create(LogWindow);
      LogMemo.SetBounds(0, 0, 1800, 1200);
      LogWindow.AdoptFilling(LogMemo, 16);
      Realise(LogWindow);
      LogWindow.SetBounds(LogWindow.Monitor.WorkareaRect.Left - 200,
        LogWindow.Monitor.WorkareaRect.Top - 200,
        LogWindow.Monitor.Width * 2, LogWindow.Monitor.Height * 2);
      Application.ProcessMessages;
      Check((LogWindow.Left >= LogWindow.Monitor.WorkareaRect.Left) and
        (LogWindow.Top >= LogWindow.Monitor.WorkareaRect.Top) and
        (LogWindow.Left + LogWindow.Width <= LogWindow.Monitor.WorkareaRect.Right) and
        (LogWindow.Top + LogWindow.Height <= LogWindow.Monitor.WorkareaRect.Bottom),
        'Oversized log window escapes monitor work area');
      Windows.GetWindowRect(LogWindow.Handle, NativeLogBounds);
      Check((NativeLogBounds.Left >= LogWindow.Monitor.WorkareaRect.Left) and
        (NativeLogBounds.Top >= LogWindow.Monitor.WorkareaRect.Top) and
        (NativeLogBounds.Right <= LogWindow.Monitor.WorkareaRect.Right) and
        (NativeLogBounds.Bottom <= LogWindow.Monitor.WorkareaRect.Bottom),
        'Native log window frame escapes monitor work area');
      PreviousPPI := 96;
      for I := 0 to 2 do
      begin
        if I = 1 then TargetPPI := 288 else TargetPPI := 144;
        LogWindow.AutoAdjustLayout(lapAutoAdjustForDPI, PreviousPPI, TargetPPI,
          LogWindow.Width, MulDiv(LogWindow.Width, TargetPPI, PreviousPPI));
        Application.ProcessMessages;
        Check((LogWindow.Left >= LogWindow.Monitor.WorkareaRect.Left) and
          (LogWindow.Top >= LogWindow.Monitor.WorkareaRect.Top) and
          (LogWindow.Left + LogWindow.Width <= LogWindow.Monitor.WorkareaRect.Right) and
          (LogWindow.Top + LogWindow.Height <= LogWindow.Monitor.WorkareaRect.Bottom),
          'DPI adjustment moved the log window outside the visible work area');
        PreviousPPI := TargetPPI;
        LogWindow.ClientWidth := 640;
        LogWindow.ClientHeight := 420;
        Application.ProcessMessages;
        Check((LogMemo.Left > 0) and (LogMemo.Top > 0) and
          (LogMemo.Left + LogMemo.Width < LogWindow.Host.ClientWidth) and
          (LogMemo.Top + LogMemo.Height < LogWindow.Host.ClientHeight),
          'Log memo border spills out of its host after resize/DPI layout');
      end;
    finally LogWindow.Free; end;

    { The dialog that asks for the password. Small and built by hand, which is
      the combination that has already put a control outside its window twice
      in this codebase. }
    Host := TForm.CreateNew(nil);
    Host.Font.Height := -13;
    Field := TCenteredEditField.Create(Host);
    Field.Parent := Host;
    Field.Width := (SHELL_WIDTH - 64 - 32) div 2;
    ReferenceEdit := Field.Edit;
    Realise(Host);
    Prompt := TPasswordPromptForm.CreateNew(Host);
    try
      Realise(Prompt);
      PasswordEdit := nil;
      PromptField := nil;
      for I := 0 to Prompt.ControlCount - 1 do
        if Prompt.Controls[I] is TCenteredEditField then
        begin
          PromptField := TCenteredEditField(Prompt.Controls[I]);
          PasswordEdit := PromptField.Edit;
        end;
      Check(Assigned(PasswordEdit), 'Password field is missing');
      Check((PasswordEdit.Font.Height = ReferenceEdit.Font.Height) and
        (PasswordEdit.Height = ReferenceEdit.Height) and
        (Prompt.Font.Height = Host.Font.Height),
        'Password prompt does not match the main form font and entry size');
      Check((PromptField.Width = Field.Width) and
        (PromptField.Height = Field.Height), 'Password field outer size mismatch');
      PasswordEdit.Text := 'abcdefgh';
      PreviousPPI := 96;
      for I := 1 to 2 do
      begin
        if I = 1 then TargetPPI := 144 else TargetPPI := 288;
        Host.AutoAdjustLayout(lapAutoAdjustForDPI, PreviousPPI, TargetPPI,
          Host.Width, MulDiv(Host.Width, TargetPPI, PreviousPPI));
        Prompt.AutoAdjustLayout(lapAutoAdjustForDPI, PreviousPPI, TargetPPI,
          Prompt.Width, MulDiv(Prompt.Width, TargetPPI, PreviousPPI));
        PreviousPPI := TargetPPI;
        Application.ProcessMessages;
        Check((PromptField.Height = Field.Height) and
          (PromptField.Width = Field.Width) and
          (NativeTextHeight(PasswordEdit) = NativeTextHeight(Field.Edit)),
          'Password dialog DPI metrics differ from home field');
        CheckCenteredText(PromptField);
        Check(Abs(2 * PromptField.Left + PromptField.Width - Prompt.ClientWidth) <= 1,
          'Password field is not centered in its dialog');
      end;
      CheckWithin(Prompt, 'password prompt');
      Prompt.Hide;
    finally
      Prompt.Free;
      Host.Free;
    end;

    Remote := TRemoteSessionForm.Create(nil);
    try
      Realise(Remote);
      CheckWithin(Remote, 'session window');
      Remote.Hide;
    finally
      Remote.Free;
    end;

    if Failures.Count > 0 then
      raise Exception.Create(LineEnding + Failures.Text);
    WriteLn('LetsAssist form layout tests: OK');
  finally
    Failures.Free;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
