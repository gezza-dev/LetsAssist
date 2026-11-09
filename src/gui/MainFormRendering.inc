procedure TLetsAssistMainForm.UpdateBannerClicked(Sender: TObject);
begin
  if not LCLIntf.OpenURL(LatestReleasePage) then
    MessageDlg(Format(StrCannotOpenUpdatePage, [LatestReleasePage]), mtError, [mbOK], 0);
end;

procedure TLetsAssistMainForm.UpdateCheckTimerTimer(Sender: TObject);
const PollInterval = 250;
      CheckInterval = 6 * 60 * 60 * 1000;
begin
  if not Assigned(FReleaseCheck) then begin
    FReleaseCheck := TReleaseCheck.Create;
    FReleaseCheck.Start;
    UpdateCheckTimer.Interval := PollInterval;
    Exit;
  end;
  if not FReleaseCheck.Finished then Exit;
  FReleaseCheck.WaitFor;
  ShowReleaseNotice(FReleaseCheck.Version);
  FreeAndNil(FReleaseCheck);
  UpdateCheckTimer.Interval := CheckInterval;
end;

procedure TLetsAssistMainForm.ShowReleaseNotice(const Version: string);
begin
  if Version = '' then Exit;
  UpdateBannerLabel.Caption := Format(StrUpdateAvailable, [Version]);
  UpdateBanner.Visible := True;
end;

procedure TLetsAssistMainForm.NetBirdDashboardClicked(Sender: TObject);
const DashboardURL = 'https://app.netbird.io/';
begin
  if not LCLIntf.OpenURL(DashboardURL) then
    MessageDlg(Format(StrCannotOpenNetBirdDashboard, [DashboardURL]), mtError, [mbOK], 0);
end;

procedure TLetsAssistMainForm.SettingsIconEnter(Sender: TObject);
begin
  FSettingsIconHovered := True;
  SettingsButton.Invalidate;
end;

procedure TLetsAssistMainForm.SettingsIconLeave(Sender: TObject);
begin
  FSettingsIconHovered := False;
  SettingsButton.Invalidate;
end;

procedure TLetsAssistMainForm.SettingsIconPaint(Sender: TObject);
var D, X, Y, Radius, I: Integer; R, Angle: Double; Surface: TColor;
  Teeth: array[0..31] of TPoint;
begin
  { Paint after the native speed-button renderer so neither its hover nor
    pressed state can replace the circular dark surface with a light square. }
  with SettingsButton.Canvas do
  begin
    Brush.Style := bsSolid;
    Pen.Style := psSolid;
    Pen.Width := 1;
    Brush.Color := SettingsIconArea.Color;
    FillRect(SettingsButton.ClientRect);
    D := Min(SettingsButton.Width, SettingsButton.Height) - 2;
    X := (SettingsButton.Width - D) div 2;
    Y := (SettingsButton.Height - D) div 2;
    Brush.Color := SettingsIconBackground.Brush.Color;
    if FSettingsIconHovered then Brush.Color := TColor($48423E);
    Pen.Color := SettingsIconBackground.Pen.Color;
    Ellipse(X, Y, X + D, Y + D);
    Surface := Brush.Color;
    Brush.Color := $DCD8D4;
    Pen.Color := $DCD8D4;
    X := SettingsButton.Width div 2;
    Y := SettingsButton.Height div 2;
    Radius := Max(1, Round(D * 0.3));
    if SettingsPanel.Visible then
    begin
      Polygon([Types.Point(X, Y - Radius), Types.Point(X + Radius, Y),
        Types.Point(X + Round(Radius * 0.65), Y), Types.Point(X + Round(Radius * 0.65), Y + Round(Radius * 0.8)),
        Types.Point(X - Round(Radius * 0.65), Y + Round(Radius * 0.8)), Types.Point(X - Round(Radius * 0.65), Y),
        Types.Point(X - Radius, Y)]);
      Brush.Color := Surface; Pen.Color := Surface;
      Rectangle(X - Round(Radius * 0.25), Y + Round(Radius * 0.2),
        X + Round(Radius * 0.25) + 1, Y + Round(Radius * 0.8) + 1);
    end else
    begin
      for I := Low(Teeth) to High(Teeth) do
      begin
        Angle := I * Pi / 16 - Pi / 2 - 3 * Pi / 32;
        if (I mod 4 = 1) or (I mod 4 = 2) then R := D * 0.3 else R := D * 0.24;
        Teeth[I] := Types.Point(X + Round(Cos(Angle) * R), Y + Round(Sin(Angle) * R));
      end;
      Polygon(Teeth);
      Radius := Max(1, Round(D * 0.1));
      Brush.Color := Surface; Pen.Color := Surface;
      Ellipse(X - Radius, Y - Radius, X + Radius + 1, Y + Radius + 1);
    end;
  end;
end;

procedure TLetsAssistMainForm.SettingsMenuMouseMove(Sender: TObject;
  Shift: TShiftState; X, Y: Integer);
var Index: Integer;
begin
  Index := SettingsMenu.ItemAtPos(Types.Point(X, Y), True);
  if (FSettingsMenuHovered = (Index >= 0)) and
    (FSettingsMenuHoverIndex = Index) then Exit;
  FSettingsMenuHoverIndex := Index;
  FSettingsMenuHovered := Index >= 0;
  SettingsMenu.Invalidate;
end;

procedure TLetsAssistMainForm.SettingsMenuMouseLeave(Sender: TObject);
begin
  if not FSettingsMenuHovered then Exit;
  FSettingsMenuHovered := False;
  SettingsMenu.Invalidate;
end;

procedure TLetsAssistMainForm.SettingsMenuDrawItem(Control: TWinControl;
  Index: Integer; ARect: TRect; State: TOwnerDrawState);
var Padding, CaptionHeight, Stroke, Radius: Integer; Border: TRect;
begin
  with SettingsMenu.Canvas do
  begin
    Brush.Style := bsSolid;
    Brush.Color := SettingsMenu.Color;
    FillRect(ARect);
    Font.Assign(SettingsMenu.Font);
    if (odSelected in State) or
      (FSettingsMenuHovered and (Index = FSettingsMenuHoverIndex)) then
      Font.Style := Font.Style + [fsBold];
    if odSelected in State then
    begin
      Stroke := Max(1, Round(PixelsPerInch / 96));
      Radius := Max(1, Round(FIELD_CORNER_RADIUS * PixelsPerInch / 96));
      Border := ARect;
      InflateRect(Border, -4 * Stroke, -3 * Stroke);
      {$IFDEF LINUX}
      PaintLinuxMenuOutline(SettingsMenu.Canvas,Border,Stroke,Radius,FIELD_FOCUS_COLOR);
      {$ELSE}
      Pen.Style := psSolid; Pen.Color := FIELD_FOCUS_COLOR; Pen.Width := Stroke;
      Brush.Style := bsClear;
      RoundRect(Border.Left, Border.Top, Border.Right, Border.Bottom, 2 * Radius, 2 * Radius);
      {$ENDIF}
    end;
    Brush.Style := bsClear;
    CaptionHeight := TextHeight('Ag');
    Padding := CaptionHeight;
    TextOut(ARect.Left + Padding, ARect.Top + (ARect.Bottom - ARect.Top - CaptionHeight) div 2,
      SettingsMenu.Items[Index]);
    Brush.Style := bsSolid;
  end;
end;
