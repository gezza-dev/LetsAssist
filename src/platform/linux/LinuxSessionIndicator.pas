unit LinuxSessionIndicator;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,Forms,StdCtrls,ExtCtrls,Controls,LetsAssistSessionIndicator,LinuxScreenCapture;
type
  { Ordinary Qt/Wayland toplevel: KWin's narrowly scoped rule excludes this
    exact title/app ID. Layer-shell surfaces cannot use that rule. }
  TLinuxSessionIndicator=class(TSessionIndicator)
  private
    FAccess:TLinuxDesktopAccess;
    FForm:TForm;
    FLabel:TLabel;
    FRuleScript:string;
    FClickable:Boolean;
    FMainPanel:TPanel;FMainButton:TButton;FMainWindowMode:Boolean;
    procedure Clicked(Sender:TObject);
    procedure Closing(Sender:TObject;var CanClose:Boolean);
  public
    constructor Create(Access:TLinuxDesktopAccess;const RuleScript:string;Host:TWinControl=nil);
    destructor Destroy;override;
    procedure Show(ControlActive:Boolean);override;
    procedure Hide;override;
    property Window:TForm read FForm;
  end;
implementation
uses Process,Graphics,Types,qt5,LetsAssistStrings,LinuxDesktopEnvironment,LinuxControlStyle;
constructor TLinuxSessionIndicator.Create(Access:TLinuxDesktopAccess;const RuleScript:string;Host:TWinControl);
var AppName:WideString;Value:QVariantH;
begin
  inherited Create;
  if Access=nil then raise Exception.Create('Linux desktop access is required');
  FAccess:=Access;FRuleScript:=ExpandFileName(RuleScript);
  if not FileExists(FRuleScript) then raise Exception.Create('KDE banner rule helper is missing');
  AppName:='org.letsassist.LetsAssist';
  Value:=QVariant_Create(PWideString(@AppName));
  try
    if not QObject_setProperty(QCoreApplication_instance(),'desktopFileName',Value) then
      raise Exception.Create('Cannot set the Wayland application ID for the banner rule');
  finally QVariant_Destroy(Value);end;
  FMainWindowMode:=LinuxIsGnome;
  if FMainWindowMode then begin
    if Host=nil then raise Exception.Create('GNOME main-window control requires a host');
    FMainPanel:=TPanel.Create(Host);FMainPanel.Name:='LinuxReceiverControl';
    FMainPanel.Parent:=Host;FMainPanel.Align:=alBottom;FMainPanel.Height:=44;FMainPanel.BevelOuter:=bvNone;FMainPanel.Visible:=False;
    FMainButton:=TButton.Create(FMainPanel);FMainButton.Parent:=FMainPanel;FMainButton.Align:=alClient;
    FMainButton.Caption:='Suspend remote control';FMainButton.OnClick:=@Clicked;
    StyleLinuxButton(FMainButton);Exit;
  end;
  FForm:=TForm.CreateNew(nil);
  FForm.Caption:='LetsAssist Session Indicator';
  FForm.BorderStyle:=bsNone;FForm.FormStyle:=fsStayOnTop;
  FForm.OnCloseQuery:=@Closing;
  FForm.ShowInTaskBar:=stNever;FForm.Position:=poDesigned;
  FForm.Color:=$00252525;FForm.Font.Color:=clWhite;
  FLabel:=TLabel.Create(FForm);FLabel.Parent:=FForm;
  FLabel.AutoSize:=False;FLabel.Align:=alClient;FLabel.Alignment:=taCenter;
  FLabel.Layout:=tlCenter;FLabel.OnClick:=@Clicked;
end;
destructor TLinuxSessionIndicator.Destroy;
begin
  try Hide;finally FMainPanel.Free;FForm.Free;inherited Destroy;end;
end;
procedure TLinuxSessionIndicator.Closing(Sender:TObject;var CanClose:Boolean);
begin
  { The local safety control must remain available while the session exists. }
  FAccess.SetInputEnabled(False);CanClose:=False;
  if FClickable and not ControlSuspended then RequestControlToggle;
end;
procedure TLinuxSessionIndicator.Clicked(Sender:TObject);
begin if FClickable then RequestControlToggle;end;
procedure TLinuxSessionIndicator.Show(ControlActive:Boolean);
var L,T,X,Y,W,H:LongInt;SW,SH:Cardinal;P:TProcess;S:string;
begin
  if FMainWindowMode then begin
    FAccess.UseMainWindowControl;
    FMainPanel.Visible:=True;FClickable:=ControlActive or ControlSuspended;
    FMainButton.Enabled:=FClickable;
    if ControlSuspended then FMainButton.Caption:='Resume remote control'
    else if ControlActive then FMainButton.Caption:='Suspend remote control'
    else FMainButton.Caption:='View-only session';
    FAccess.SetInputEnabled(ControlActive);Exit;
  end;
  { Text-state changes keep the same bounds, so a local suspension/reactivation
    never moves the protected area while input is enabled. }
  if not FForm.Visible then begin
    FAccess.SetInputEnabled(False);
    FAccess.GetLogicalGeometry(L,T,SW,SH);
    FForm.Canvas.Font.Assign(FForm.Font);
    W:=FForm.Canvas.TextWidth(StrRemoteControlActive);
    X:=FForm.Canvas.TextWidth(StrRemoteControlSuspended);if X>W then W:=X;
    X:=FForm.Canvas.TextWidth(StrSessionActive);if X>W then W:=X;
    Inc(W,2*SESSION_INDICATOR_PADDING_X);
    H:=FForm.Canvas.TextHeight('Ag')+2*SESSION_INDICATOR_PADDING_Y;
    SessionIndicatorPosition(SW,W,SESSION_INDICATOR_TOP_MARGIN,X,Y);
    if Y+H>SH then raise Exception.Create('Session banner does not fit the selected monitor');
    P:=TProcess.Create(nil);
    try
      P.Executable:='/usr/bin/python3';P.Parameters.Add(FRuleScript);
      P.Parameters.Add('--update-placement');P.Parameters.Add('--position');
      P.Parameters.Add(IntToStr(L+X));P.Parameters.Add(IntToStr(T+Y));
      P.Parameters.Add('--size');P.Parameters.Add(IntToStr(W));P.Parameters.Add(IntToStr(H));
      P.Options:=[poWaitOnExit];P.Execute;
      if P.ExitStatus<>0 then raise Exception.Create('Cannot enforce the KDE session banner rule');
    finally P.Free;end;
    FForm.SetBounds(L+X,T+Y,W,H);
    FAccess.SetBannerProtection(X,Y,W,H);
  end;
  FClickable:=ControlActive or ControlSuspended;
  if ControlActive then S:=StrRemoteControlActive
  else if ControlSuspended then S:=StrRemoteControlSuspended else S:=StrSessionActive;
  FLabel.Caption:=S;FForm.Show;
end;
procedure TLinuxSessionIndicator.Hide;
begin
  if FAccess<>nil then FAccess.SetInputEnabled(False);
  FClickable:=False;if FMainPanel<>nil then FMainPanel.Visible:=False;
  if FForm<>nil then FForm.Hide;
end;
end.
