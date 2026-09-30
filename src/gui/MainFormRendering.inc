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
var D, X, Y, Radius, I: Integer;
begin
  { Paint after the native speed-button renderer so neither its hover nor
    pressed state can replace the circular dark surface with a light square. }
  with SettingsButton.Canvas do
  begin
    Brush.Style := bsSolid;
    Pen.Style := psSolid;
    Brush.Color := SettingsIconArea.Color;
    FillRect(SettingsButton.ClientRect);
    D := Min(SettingsButton.Width, SettingsButton.Height) - 2;
    X := (SettingsButton.Width - D) div 2;
    Y := (SettingsButton.Height - D) div 2;
    Brush.Color := SettingsIconBackground.Brush.Color;
    if FSettingsIconHovered or SettingsPanel.Visible then Brush.Color := TColor($48423E);
    Pen.Color := SettingsIconBackground.Pen.Color;
    Ellipse(X, Y, X + D, Y + D);
    Radius := Max(1, Round(D / 22));
    Brush.Color := $DCD8D4;
    Pen.Color := $DCD8D4;
    X := SettingsButton.Width div 2;
    for I := -1 to 1 do
    begin
      Y := SettingsButton.Height div 2 + I * (D div 5);
      Ellipse(X - Radius, Y - Radius, X + Radius + 1, Y + Radius + 1);
    end;
  end;
end;
procedure TLetsAssistMainForm.SettingsMenuDrawItem(Control: TWinControl;
  Index: Integer; ARect: TRect; State: TOwnerDrawState);
var Padding, CaptionHeight, Stroke, Radius: Integer; Border: TRect;
begin
  with SettingsMenu.Canvas do
  begin
    Brush.Color := SettingsMenu.Color;
    FillRect(ARect);
    Font.Assign(SettingsMenu.Font);
    if odSelected in State then
    begin
      Font.Style := Font.Style + [fsBold];
      Stroke := Max(1, Round(PixelsPerInch / 96));
      Radius := Max(1, Round(FIELD_CORNER_RADIUS * PixelsPerInch / 96));
      Border := ARect;
      InflateRect(Border, -4 * Stroke, -3 * Stroke);
      Pen.Style := psSolid; Pen.Color := FIELD_FOCUS_COLOR; Pen.Width := Stroke;
      Brush.Style := bsClear;
      RoundRect(Border.Left, Border.Top, Border.Right, Border.Bottom, 2 * Radius, 2 * Radius);
    end;
    CaptionHeight := TextHeight('Ag');
    Padding := CaptionHeight;
    TextOut(ARect.Left + Padding, ARect.Top + (ARect.Bottom - ARect.Top - CaptionHeight) div 2,
      SettingsMenu.Items[Index]);
    Brush.Style := bsSolid;
  end;
end;
