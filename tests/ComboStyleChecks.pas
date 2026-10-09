unit ComboStyleChecks;
{$mode objfpc}{$H+}
interface
procedure RunComboStyleChecks;
procedure RunTextHintStyleChecks;
procedure RunFieldBorderChecks;
implementation
uses Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Graphics, Windows, Types,
  LetsAssistTheme, GuiLayout, WindowsFieldStyle;
procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;
procedure CheckDarkPaint(Combo: TComboBox);
var Info: TComboBoxInfo; Shot: Graphics.TBitmap; R: TRect; Brush: HBRUSH; DC: HDC;
begin
  FillChar(Info, SizeOf(Info), 0); Info.cbSize := SizeOf(Info);
  Check(GetComboBoxInfo(Combo.Handle, @Info), 'Combo information unavailable');
  Shot := Graphics.TBitmap.Create;
  try
    Shot.SetSize(Combo.Width, Combo.Height);
    SendMessage(Combo.Handle, WM_PRINT, Shot.Canvas.Handle, PRF_CLIENT or PRF_CHILDREN);
    Check(ColorToRGB(Shot.Canvas.Pixels[Info.rcButton.Left+2,
      (Info.rcButton.Top+Info.rcButton.Bottom) div 2])=ColorToRGB(THEME_FIELD),
      'Dark combo arrow background is light');
    Combo.DroppedDown := True; Application.ProcessMessages;
    DC := GetDC(Combo.Handle);
    try
      Check(GetPixel(DC,Info.rcButton.Left+2,(Info.rcButton.Top+Info.rcButton.Bottom) div 2)=ColorToRGB(THEME_FIELD),
        'Open combo arrow background is light');
    finally ReleaseDC(Combo.Handle,DC);end;
    GetClientRect(Info.hwndList, R);
    Shot.SetSize(R.Right, R.Bottom);
    SendMessage(Info.hwndList, WM_PRINTCLIENT, Shot.Canvas.Handle, PRF_CLIENT);
    Check(ColorToRGB(Shot.Canvas.Pixels[4,Combo.ItemHeight+4])=ColorToRGB(THEME_FIELD),
      'Dark combo popup background is light');
    Brush := HBRUSH(SendMessage(Combo.Handle, WM_CTLCOLORLISTBOX,
      Shot.Canvas.Handle, Info.hwndList));
    Check(Brush<>0, 'Popup background brush missing');
    Check(GetTextColor(Shot.Canvas.Handle)=ColorToRGB(THEME_TEXT),
      'Dark popup text is not light');
    Combo.DroppedDown := False;
  finally Shot.Free; end;
end;
procedure RunComboStyleChecks;
var Form: TForm; Combo: TComboBox; Host: TPanel;
  Layout: TEditableComboLayout; Choice, Scale: Integer;
begin
  Form := TForm.CreateNew(nil);
  Layout := nil;
  try
    Host := TPanel.Create(Form);Host.Parent := Form;
    Combo := TComboBox.Create(Form);Combo.Parent := Host;
    Combo.Items.Add('First');Combo.Items.Add('Second');Combo.Items.Add('Third');
    Form.Show;
    for Choice:=0 to 1 do
    begin
      FreeAndNil(Layout);
      if Choice=0 then Combo.Style:=csOwnerDrawFixed
      else begin Combo.Style:=csDropDown;Layout:=TEditableComboLayout.Create(Combo,Host);end;
      for Scale:=1 to 3 do
      begin
        Form.ClientWidth:=400*Scale;Form.ClientHeight:=120*Scale;
        Host.SetBounds(20*Scale,20*Scale,280*Scale,40*Scale);
        Combo.Font.Height:=-19*Scale;
        Combo.SetBounds(0,0,Host.Width,Host.Height);
        if Choice=0 then FitChoiceCombo(Combo) else Layout.Update;
        Combo.ItemIndex:=0;
        SetApplicationTheme(1);ApplyTheme(Form);Application.ProcessMessages;
        CheckDarkPaint(Combo);
        RecreateWnd(Combo);Application.ProcessMessages;
        if Choice=1 then Layout.Update;
        CheckDarkPaint(Combo);
        SetApplicationTheme(0);ApplyTheme(Form);Application.ProcessMessages;
        Check(Combo.Color=THEME_FIELD,'Light combo field color mismatch');
        SetApplicationTheme(1);ApplyTheme(Form);Application.ProcessMessages;
        CheckDarkPaint(Combo);
        Combo.SetFocus;
        SendMessage(Combo.Handle,WM_KEYDOWN,VK_DOWN,0);
        Check(Combo.ItemIndex=1,'Native keyboard selection lost');
        if Choice=1 then begin
          Combo.Text:='123 456';Check(Combo.Text='123 456','Editable combo input lost');
        end;
      end;
    end;
    WriteLn('PASS combo theme: popup/arrow colors, light/dark switching, 100/200/300%, handle recreation, selection and editable input');
  finally Layout.Free;Form.Free;SetApplicationTheme(1);end;
end;

function HintPixels(Edit: HWND): Integer;
var Shot: Graphics.TBitmap; R: TRect; X,Y: Integer;
begin
  Result:=0;GetClientRect(Edit,R);
  Shot:=Graphics.TBitmap.Create;
  try
    Shot.SetSize(R.Right,R.Bottom);
    SendMessage(Edit,WM_PRINT,Shot.Canvas.Handle,PRF_CLIENT);
    for Y:=3 to Shot.Height-4 do for X:=8 to Shot.Width-9 do
      if ColorToRGB(Shot.Canvas.Pixels[X,Y])=ColorToRGB(THEME_MUTED) then Inc(Result);
  finally Shot.Free;end;
end;

procedure RunTextHintStyleChecks;
var Form: TForm; Edit: TEdit; Combo: TComboBox; Host: TPanel;
  Layout: TEditableComboLayout; Info: TComboBoxInfo; Scale: Integer;
begin
  Form:=TForm.CreateNew(nil);Layout:=nil;
  try
    Edit:=TEdit.Create(Form);Edit.Parent:=Form;Edit.Text:='';
    Edit.TextHint:='proxy.example.com';
    Host:=TPanel.Create(Form);Host.Parent:=Form;
    Combo:=TComboBox.Create(Form);Combo.Parent:=Host;Combo.Text:='';
    Combo.TextHint:='Remote ID or address';
    Layout:=TEditableComboLayout.Create(Combo,Host);Form.Show;
    for Scale:=1 to 3 do
    begin
      Form.ClientWidth:=400*Scale;Form.ClientHeight:=150*Scale;
      Edit.Font.Height:=-19*Scale;Edit.SetBounds(20*Scale,20*Scale,320*Scale,40*Scale);
      Host.SetBounds(20*Scale,70*Scale,320*Scale,40*Scale);
      Combo.Font.Height:=-19*Scale;Layout.Update;
      SetApplicationTheme(1);ApplyTheme(Form);Application.ProcessMessages;
      Edit.SetFocus;
      Check(HintPixels(Edit.Handle)>0,'Dark edit hint contrast was not increased');
      FillChar(Info,SizeOf(Info),0);Info.cbSize:=SizeOf(Info);
      Check(GetComboBoxInfo(Combo.Handle,@Info),'Editable combo information unavailable');
      Combo.SetFocus;
      Check(HintPixels(Info.hwndItem)>0,'Dark Remote ID hint contrast was not increased');
      Check((Edit.Text='') and (Combo.Text=''),'Hint became a submitted value');
      Edit.TextHint:='443';
      Check(HintPixels(Edit.Handle)>0,'Changed proxy port hint was lost');
      Edit.Text:='saved.example';Combo.Text:='123 456';
      Check(HintPixels(Edit.Handle)=0,'Hint painted over entered proxy data');
      Check(HintPixels(Info.hwndItem)=0,'Hint painted over entered Remote ID');
      Edit.Text:='';Combo.Text:='';
      RecreateWnd(Edit);RecreateWnd(Combo);Layout.Update;Application.ProcessMessages;
      GetComboBoxInfo(Combo.Handle,@Info);
      Check((HintPixels(Edit.Handle)>0) and (HintPixels(Info.hwndItem)>0),
        'Dark hint lost after handle recreation');
      SetApplicationTheme(0);ApplyTheme(Form);Application.ProcessMessages;
      Check(HintPixels(Edit.Handle)=0,'Dark hint painter changed the light theme');
    end;
    WriteLn('PASS text hints: dark contrast, focused/empty fields, dynamic proxy port, real input, light theme, 100/200/300% and handle recreation');
  finally Layout.Free;Form.Free;SetApplicationTheme(1);end;
end;

procedure CheckRounded(Target: TWinControl; Scale: Integer);
var Shot,FormShot: Graphics.TBitmap; R: TRect; X,Y,Blended: Integer; Origin: TPoint;
  Pixel,Outside,Fill,Border: TColor;
begin
  TWinControl(GetParentForm(Target).FindComponent('FocusSink')).SetFocus;
  StyleWindowsField(Target);Application.ProcessMessages;
  GetWindowRect(Target.Handle,R);
  Shot:=Graphics.TBitmap.Create;
  try
    Shot.SetSize(R.Width,R.Height);
    Origin:=Types.Point(R.Left,R.Top);ScreenToClient(GetParentForm(Target).Handle,Origin);
    FormShot:=GetParentForm(Target).GetFormImage;
    try Shot.Canvas.CopyRect(Types.Rect(0,0,R.Width,R.Height),FormShot.Canvas,
      Types.Rect(Origin.X,Origin.Y,Origin.X+R.Width,Origin.Y+R.Height));
    finally FormShot.Free;end;
    Outside:=ColorToRGB(Target.Parent.Color);Fill:=ColorToRGB(Target.Color);
    Border:=ColorToRGB(THEME_FIELD_BORDER);
    Pixel:=ColorToRGB(Shot.Canvas.Pixels[0,0]);
    Check((Pixel<>Fill) and (Pixel<>Border),
      'Rounded corner did not reveal the parent background');
    Blended:=0;
    for Y:=0 to FIELD_CORNER_RADIUS*Scale-1 do
      for X:=0 to FIELD_CORNER_RADIUS*Scale-1 do
      begin
        Pixel:=ColorToRGB(Shot.Canvas.Pixels[X,Y]);
        if (Pixel<>Outside) and (Pixel<>Fill) and (Pixel<>Border) then Inc(Blended);
      end;
    Check(Blended>0,'Field corner has no antialiased transition');
    Check(ColorToRGB(Shot.Canvas.Pixels[R.Width div 2,0])=Border,
      'Rounded field resting border color mismatch: '+Target.ClassName+' scale='+IntToStr(Scale)+
      ' actual='+IntToHex(ColorToRGB(Shot.Canvas.Pixels[R.Width div 2,0]),6)+' expected='+IntToHex(Border,6));
  finally Shot.Free;end;
end;

procedure RunFieldBorderChecks;
var Form: TForm; Host: TPanel; Edit: TEdit; Combo: TComboBox; Memo: TMemo;
  Scale,Mode: Integer; Shot: Graphics.TBitmap; OldText: string; FocusSink: TButton;
  ForegroundThread:DWORD; InputAttached:Boolean;
begin
  Form:=TForm.CreateNew(nil);
  try
    FocusSink:=TButton.Create(Form);FocusSink.Parent:=Form;FocusSink.Name:='FocusSink';
    FocusSink.SetBounds(350,20,30,30);FocusSink.Caption:='X';
    Host:=TPanel.Create(Form);Host.Parent:=Form;Host.Name:='SampleField';
    Host.BevelOuter:=bvLowered;
    Edit:=TEdit.Create(Form);Edit.Parent:=Host;Edit.BorderStyle:=bsNone;
    Edit.Text:='Native text';
    Combo:=TComboBox.Create(Form);Combo.Parent:=Form;
    Combo.Style:=csOwnerDrawFixed;Combo.Items.Add('First');Combo.Items.Add('Second');Combo.ItemIndex:=0;
    Memo:=TMemo.Create(Form);Memo.Parent:=Form;Memo.ScrollBars:=ssAutoBoth;
    Memo.WordWrap:=False;Memo.Text:='Native memo text';
    Form.Show;
    for Mode:=0 to 1 do for Scale:=1 to 3 do
    begin
      Form.PixelsPerInch:=96*Scale;
      Form.ClientWidth:=400*Scale;Form.ClientHeight:=340*Scale;
      FocusSink.SetBounds(350*Scale,20*Scale,30*Scale,30*Scale);
      Host.SetBounds(20*Scale,20*Scale,320*Scale,40*Scale);
      Edit.Font.Height:=-19*Scale;Edit.SetBounds(8*Scale,8*Scale,304*Scale,24*Scale);
      Combo.Font.Height:=-19*Scale;Combo.SetBounds(20*Scale,80*Scale,320*Scale,40*Scale);
      FitChoiceCombo(Combo);
      Memo.Font.Height:=-19*Scale;Memo.SetBounds(20*Scale,140*Scale,320*Scale,140*Scale);
      SetApplicationTheme(Mode);ApplyTheme(Form);Application.ProcessMessages;
      Form.ActiveControl:=nil;Application.ProcessMessages;
      CheckRounded(Host,Scale);CheckRounded(Combo,Scale);CheckRounded(Memo,Scale);
      RecreateWnd(Host);RecreateWnd(Combo);RecreateWnd(Memo);
      Application.ProcessMessages;
      CheckRounded(Host,Scale);CheckRounded(Combo,Scale);CheckRounded(Memo,Scale);
      Check(Edit.Text='Native text','Rounded editor changed its value');
      Combo.ItemIndex:=1;Check(Combo.Text='Second','Rounded combo selection failed');Combo.ItemIndex:=0;
      Memo.Text:=StringOfChar('x',400)+#13#10+'Second line';
      Application.ProcessMessages;
      Check((GetWindowLongPtr(Memo.Handle,GWL_STYLE) and WS_HSCROLL)<>0,'Rounded memo lost native overflow scrollbar');
      OldText:=Memo.Text;Memo.SetFocus;SendMessage(Memo.Handle,WM_CHAR,Ord('Z'),0);
      Check(Memo.Text<>OldText,'Rounded memo lost native editing');Memo.Text:='Native memo text';
      { A build launched in the background does not automatically get native
        foreground focus, which the blue border deliberately requires. }
      ForegroundThread:=GetWindowThreadProcessId(GetForegroundWindow,nil);
      InputAttached:=(ForegroundThread<>GetCurrentThreadId) and
        AttachThreadInput(GetCurrentThreadId,ForegroundThread,True);
      try
        SetForegroundWindow(Form.Handle);Edit.SetFocus;
      finally
        if InputAttached then AttachThreadInput(GetCurrentThreadId,ForegroundThread,False);
      end;
      Application.ProcessMessages;StyleWindowsField(Edit);
      Shot:=Form.GetFormImage;
      try
        Check(ColorToRGB(Shot.Canvas.Pixels[Host.Left+Host.Width div 2,Host.Top])=$BD731F,
          Format('Focused field did not acquire the blue rounded border: mode=%d scale=%d pixel=%x focus=%x edit=%x foreground=%x form=%x',
            [Mode,Scale,ColorToRGB(Shot.Canvas.Pixels[Host.Left+Host.Width div 2,Host.Top]),GetFocus,Edit.Handle,GetForegroundWindow,Form.Handle]));
        if Scale=1 then Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../rounded-fields-'+IntToStr(Mode)+'.bmp');
      finally Shot.Free;end;
    end;
    WriteLn('PASS rounded fields: Mac radius, light/dark, antialias, 100/200/300%, native input/scrollbars, focus and handle recreation');
  finally Form.Free;SetApplicationTheme(1);end;
end;
end.
