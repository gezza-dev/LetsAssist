unit ButtonStyleChecks;
{$mode objfpc}{$H+}
interface
procedure RunButtonStyleChecks;
implementation
uses Classes, SysUtils, Forms, Controls, StdCtrls, Graphics, Windows,
  LetsAssistTheme, GuiButtonPalette, LMessages, Buttons;
type
  TClickCounter = class
    Count: Integer;
    procedure Click(Sender: TObject);
  end;
procedure TClickCounter.Click(Sender: TObject);
begin Inc(Count); end;
procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;
procedure CheckPaint(Form: TForm; Button: TButton; Expected: TColor);
var Shot: Graphics.TBitmap; X,Y,Radius,Blended:Integer; Pixel,Background:TColor;
begin
  Button.Repaint;
  Application.ProcessMessages;
  Shot := Form.GetFormImage;
  try
    Check(ColorToRGB(Shot.Canvas.Pixels[Button.Left+Button.Width div 5,
      Button.Top+Button.Height div 2]) = Expected,
      Format('Native button state color: expected %x, got %x; hover %s',
        [Expected,ColorToRGB(Shot.Canvas.Pixels[Button.Left+Button.Width div 5,
        Button.Top+Button.Height div 2]),BoolToStr(Button.MouseInClient,True)]));
    Radius := Round(Button.Height*0.15);
    Background := ColorToRGB(Form.Color);
    Blended := 0;
    for Y := 0 to Radius-1 do
      for X := 0 to Radius-1 do
      begin
        Pixel := ColorToRGB(Shot.Canvas.Pixels[Button.Left+X,Button.Top+Y]);
        if (Pixel<>Background) and (Pixel<>Expected) then Inc(Blended);
      end;
    Check(Blended>=3,'Button corner has no antialiased transition');
  finally Shot.Free; end;
  Check(Button.Font.Color = BUTTON_TEXT, 'Button text must stay white');
end;
procedure RunButtonStyleChecks;
var Form: TForm; Button: TButton; Counter: TClickCounter;
  Mode, Scale: Integer;Action:TSpeedButton;Normal,Hot:Graphics.TBitmap;
begin
  Counter := TClickCounter.Create;
  Form := TForm.CreateNew(nil);
  try
    Button := TButton.Create(Form);
    Button.Parent := Form;
    Button.Caption := 'Connect';
    Button.OnClick := @Counter.Click;
    for Mode := 0 to 1 do
      for Scale := 1 to 3 do
      begin
        Form.ClientWidth := 400*Scale;Form.ClientHeight := 100*Scale;
        Button.SetBounds(20*Scale,20*Scale,280*Scale,44*Scale);
        Button.Font.Height := -19*Scale;
        SetApplicationTheme(Mode);ApplyTheme(Form);ApplyTheme(Form);
        Form.Show;Application.ProcessMessages;
        CheckPaint(Form,Button,BUTTON_NORMAL);
        Button.Perform(CM_MOUSEENTER,0,0);
        CheckPaint(Form,Button,BUTTON_HOVER);
        SendMessage(Button.Handle,BM_SETSTATE,1,0);
        CheckPaint(Form,Button,BUTTON_PRESSED);
        SendMessage(Button.Handle,BM_SETSTATE,0,0);
        Button.Perform(CM_MOUSELEAVE,0,0);
        CheckPaint(Form,Button,BUTTON_NORMAL);
        Button.Enabled := False;
        CheckPaint(Form,Button,BUTTON_DISABLED);
        Button.Enabled := True;
        RecreateWnd(Button);
        CheckPaint(Form,Button,BUTTON_NORMAL);
        Button.SetFocus;
        SendMessage(Button.Handle,WM_KEYDOWN,VK_SPACE,0);
        SendMessage(Button.Handle,WM_KEYUP,VK_SPACE,0);
        Check(Counter.Count = Mode*3+Scale,
          'Native Space activation lost or duplicated after theme changes');
      end;
    Action:=TSpeedButton.Create(Form);Action.Parent:=Form;Action.Flat:=True;
    Action.SetBounds(330,20,44,44);Action.Caption:='+';
    for Mode:=0 to 1 do begin
      SetApplicationTheme(Mode);ApplyTheme(Form);
      Action.Perform(CM_MOUSELEAVE,0,0);Normal:=Form.GetFormImage;
      Action.Perform(CM_MOUSEENTER,0,0);Hot:=Form.GetFormImage;
      try
        Check(ColorToRGB(Normal.Canvas.Pixels[Action.Left+4,Action.Top+4])<>
          ColorToRGB(Hot.Canvas.Pixels[Action.Left+4,Action.Top+4]),
          'Flat file action buttons have no native hover feedback');
      finally Normal.Free;Hot.Free;Action.Perform(CM_MOUSELEAVE,0,0);end;
    end;
    WriteLn('PASS button palette: light/dark, normal/hover/pressed/disabled, 100/200/300%, handle recreation and native keyboard activation');
  finally Form.Free;Counter.Free;SetApplicationTheme(1);end;
end;
end.
