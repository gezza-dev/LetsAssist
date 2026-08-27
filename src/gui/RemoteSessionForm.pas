unit RemoteSessionForm;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  Controls,
  ExtCtrls,
  Forms,
  Graphics,
  StdCtrls;

type
  TRemoteSessionForm = class(TForm)
    ButtonClose: TButton;
    ButtonFullScreen: TButton;
    ButtonRequestKeyFrame: TButton;
    ButtonStopControl: TButton;
    ImageRemoteVideo: TImage;
    LabelSessionState: TLabel;
    PanelToolbar: TPanel;
    procedure ButtonCloseClick(Sender: TObject);
    procedure ButtonFullScreenClick(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDeactivate(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ImageRemoteVideoMouseDown(Sender: TObject;
      Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ImageRemoteVideoMouseLeave(Sender: TObject);
    procedure ImageRemoteVideoMouseMove(Sender: TObject;
      Shift: TShiftState; X, Y: Integer);
    procedure ImageRemoteVideoMouseUp(Sender: TObject;
      Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ImageRemoteVideoMouseWheel(Sender: TObject;
      Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint;
      var Handled: Boolean);
  private
    FControlActive: Boolean;
    FConsumedEscapeKey: Boolean;
    FFullScreen: Boolean;
    FNormalBounds: TRect;
    FOnInputCaptureLost: TNotifyEvent;
    FOnRemoteKeyDown: TKeyEvent;
    FOnRemoteKeyUp: TKeyEvent;
    FOnRemoteMouseDown: TMouseEvent;
    FOnRemoteMouseMove: TMouseMoveEvent;
    FOnRemoteMouseUp: TMouseEvent;
    FOnRemoteMouseWheel: TMouseWheelEvent;
    procedure ApplyPointerCursor(X, Y: Integer);
    procedure ExitFullScreen;
    procedure NotifyInputCaptureLost;
    procedure ToggleFullScreen;
  public
    procedure ClearVideo(AHideWindow: Boolean);
    procedure SetControlState(AAvailable, APending, AActive: Boolean);
    procedure SetSessionState(const AText: string; AConnected: Boolean);
    procedure SetVideoPicture(APicture: TGraphic; const AStatus: string;
      AShowWindow: Boolean);
    procedure ShowRemoteWindow;
    property OnInputCaptureLost: TNotifyEvent read FOnInputCaptureLost
      write FOnInputCaptureLost;
    property OnRemoteKeyDown: TKeyEvent read FOnRemoteKeyDown
      write FOnRemoteKeyDown;
    property OnRemoteKeyUp: TKeyEvent read FOnRemoteKeyUp
      write FOnRemoteKeyUp;
    property OnRemoteMouseDown: TMouseEvent read FOnRemoteMouseDown
      write FOnRemoteMouseDown;
    property OnRemoteMouseMove: TMouseMoveEvent read FOnRemoteMouseMove
      write FOnRemoteMouseMove;
    property OnRemoteMouseUp: TMouseEvent read FOnRemoteMouseUp
      write FOnRemoteMouseUp;
    property OnRemoteMouseWheel: TMouseWheelEvent read FOnRemoteMouseWheel
      write FOnRemoteMouseWheel;
  end;

implementation

uses
  LCLType,
  LetsAssistRemoteInputCoordinates;

{$R *.lfm}

procedure TRemoteSessionForm.ApplyPointerCursor(X, Y: Integer);
begin
  if ShouldHideLocalPreviewCursor(FControlActive,
    ImageRemoteVideo.Width, ImageRemoteVideo.Height,
    ImageRemoteVideo.Picture.Width, ImageRemoteVideo.Picture.Height, X, Y) then
    ImageRemoteVideo.Cursor := crNone
  else
    ImageRemoteVideo.Cursor := crDefault;
end;

procedure TRemoteSessionForm.NotifyInputCaptureLost;
begin
  ImageRemoteVideo.Cursor := crDefault;
  if Assigned(FOnInputCaptureLost) then
    FOnInputCaptureLost(Self);
end;

procedure TRemoteSessionForm.ToggleFullScreen;
begin
  if FFullScreen then
  begin
    ExitFullScreen;
    Exit;
  end;
  FNormalBounds := BoundsRect;
  FFullScreen := True;
  BorderStyle := bsNone;
  WindowState := wsMaximized;
  ButtonFullScreen.Caption := 'Exit full screen';
end;

procedure TRemoteSessionForm.ExitFullScreen;
begin
  if not FFullScreen then
    Exit;
  WindowState := wsNormal;
  BorderStyle := bsSizeable;
  BoundsRect := FNormalBounds;
  FFullScreen := False;
  ButtonFullScreen.Caption := 'Full screen (F11)';
end;

procedure TRemoteSessionForm.ButtonCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TRemoteSessionForm.ButtonFullScreenClick(Sender: TObject);
begin
  ToggleFullScreen;
end;

procedure TRemoteSessionForm.FormClose(Sender: TObject;
  var CloseAction: TCloseAction);
begin
  ExitFullScreen;
  NotifyInputCaptureLost;
  CloseAction := caHide;
end;

procedure TRemoteSessionForm.FormDeactivate(Sender: TObject);
begin
  NotifyInputCaptureLost;
end;

procedure TRemoteSessionForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_F11 then
  begin
    ToggleFullScreen;
    Key := 0;
    Exit;
  end;
  if FFullScreen and (Key = VK_ESCAPE) then
  begin
    FConsumedEscapeKey := True;
    ExitFullScreen;
    Key := 0;
    Exit;
  end;
  if Assigned(FOnRemoteKeyDown) then
    FOnRemoteKeyDown(Sender, Key, Shift);
end;

procedure TRemoteSessionForm.FormKeyUp(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_F11 then
    Exit;
  if (Key = VK_ESCAPE) and FConsumedEscapeKey then
  begin
    FConsumedEscapeKey := False;
    Key := 0;
    Exit;
  end;
  if Assigned(FOnRemoteKeyUp) then
    FOnRemoteKeyUp(Sender, Key, Shift);
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseDown(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  SetFocus;
  ApplyPointerCursor(X, Y);
  if Assigned(FOnRemoteMouseDown) then
    FOnRemoteMouseDown(Sender, Button, Shift, X, Y);
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseLeave(Sender: TObject);
begin
  ImageRemoteVideo.Cursor := crDefault;
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseMove(Sender: TObject;
  Shift: TShiftState; X, Y: Integer);
begin
  ApplyPointerCursor(X, Y);
  if Assigned(FOnRemoteMouseMove) then
    FOnRemoteMouseMove(Sender, Shift, X, Y);
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseUp(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  ApplyPointerCursor(X, Y);
  if Assigned(FOnRemoteMouseUp) then
    FOnRemoteMouseUp(Sender, Button, Shift, X, Y);
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseWheel(Sender: TObject;
  Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint;
  var Handled: Boolean);
begin
  if Assigned(FOnRemoteMouseWheel) then
    FOnRemoteMouseWheel(Sender, Shift, WheelDelta, MousePos, Handled);
end;

procedure TRemoteSessionForm.ClearVideo(AHideWindow: Boolean);
begin
  SetControlState(False, False, False);
  ImageRemoteVideo.Picture.Clear;
  LabelSessionState.Caption := 'No remote video';
  if AHideWindow then
  begin
    ExitFullScreen;
    Hide;
  end;
end;

procedure TRemoteSessionForm.SetControlState(AAvailable, APending,
  AActive: Boolean);
begin
  if FControlActive and not AActive then
    NotifyInputCaptureLost;
  FControlActive := AActive;
  if AActive then
    ButtonStopControl.Caption := 'Stop control'
  else if APending then
    ButtonStopControl.Caption := 'Control pending'
  else
    ButtonStopControl.Caption := 'Request control';
  ButtonStopControl.Enabled := AActive or AAvailable;
  if not AActive then
    ImageRemoteVideo.Cursor := crDefault;
end;

procedure TRemoteSessionForm.SetSessionState(const AText: string;
  AConnected: Boolean);
begin
  LabelSessionState.Caption := AText;
  ButtonRequestKeyFrame.Enabled := AConnected;
end;

procedure TRemoteSessionForm.SetVideoPicture(APicture: TGraphic;
  const AStatus: string; AShowWindow: Boolean);
begin
  ImageRemoteVideo.Picture.Assign(APicture);
  LabelSessionState.Caption := AStatus;
  if AShowWindow and not Visible then
    ShowRemoteWindow;
end;

procedure TRemoteSessionForm.ShowRemoteWindow;
begin
  DoubleBuffered := True;
  if WindowState = wsMinimized then
    WindowState := wsNormal;
  Show;
  BringToFront;
end;

end.
