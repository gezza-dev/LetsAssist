unit LinuxSessionIndicator;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,Forms,StdCtrls,ExtCtrls,Controls,LetsAssistSessionIndicator,LinuxScreenCapture,LinuxSessionBorder;
type
  { Ordinary Qt/Wayland toplevel: KWin's narrowly scoped rule excludes this
    exact title/app ID. Layer-shell surfaces cannot use that rule. }
  TLinuxSessionIndicator=class(TSessionIndicator)
  private
    FAccess:TLinuxDesktopAccess;
    FBorder:TLinuxSessionBorder;
    FBorderRuleApplied:Boolean;
    FBorderL,FBorderT,FBorderW,FBorderH:LongInt;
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
  if LinuxIsKDE and not FileExists(FRuleScript) then raise Exception.Create('KDE banner rule helper is missing');
  AppName:='org.letsassist.LetsAssist';
  Value:=QVariant_Create(PWideString(@AppName));
  try
    if not QObject_setProperty(QCoreApplication_instance(),'desktopFileName',Value) then
      raise Exception.Create('Cannot set the Wayland application ID for the banner rule');
  finally QVariant_Destroy(Value);end;
  { Only KWin supports the capture-excluded overlay. Other desktops keep
    the local safety control in the main window, including an unknown session. }
  FMainWindowMode:=not LinuxIsKDE;
  if LinuxIsKDE then FBorder:=TLinuxSessionBorder.Create;
  if FMainWindowMode then begin
    if Host=nil then raise Exception.Create('Main-window session control requires a host');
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
  { Match the Windows/macOS local session indicator palette. }
  FForm.Color:=$00C2F4FF;FForm.Font.Color:=clBlack;
  FLabel:=TLabel.Create(FForm);FLabel.Parent:=FForm;
  FLabel.Font.Color:=clBlack;FLabel.Transparent:=True;
  FLabel.AutoSize:=False;FLabel.Align:=alClient;FLabel.Alignment:=taCenter;
  FLabel.Layout:=tlCenter;FLabel.OnClick:=@Clicked;
end;
destructor TLinuxSessionIndicator.Destroy;
begin
  try Hide;finally FBorder.Free;FMainPanel.Free;FForm.Free;inherited Destroy;end;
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
var L,T,X,Y,W,H,I:LongInt;SW,SH:Cardinal;P:TProcess;S:string;
const Edges:array[0..3]of string=('top','bottom','left','right');
begin
  if FBorder<>nil then begin
    if ControlActive or ControlSuspended then begin
      FAccess.GetLogicalGeometry(L,T,SW,SH);
      if not FBorderRuleApplied or (FBorderL<>L) or (FBorderT<>T) or (FBorderW<>SW) or (FBorderH<>SH) then begin
        for I:=0 to 3 do begin
          X:=L;Y:=T;W:=SW;H:=3;
          case I of
           1:Y:=T+LongInt(SH)-3;
           2:begin Y:=T+3;W:=3;H:=LongInt(SH)-6;end;
           3:begin X:=L+LongInt(SW)-3;Y:=T+3;W:=3;H:=LongInt(SH)-6;end;
          end;
          P:=TProcess.Create(nil);
          try
            P.Executable:='/usr/bin/python3';P.Parameters.Add(FRuleScript);
            P.Parameters.Add('--apply');P.Parameters.Add('--border-edge');P.Parameters.Add(Edges[I]);
            P.Parameters.Add('--position');P.Parameters.Add(IntToStr(X));P.Parameters.Add(IntToStr(Y));
            P.Parameters.Add('--size');P.Parameters.Add(IntToStr(W));P.Parameters.Add(IntToStr(H));
            P.Options:=[poWaitOnExit];P.Execute;
            if P.ExitStatus<>0 then raise Exception.Create('Cannot place/exclude the KDE screen edge');
          finally P.Free;end;
        end;
        FBorderRuleApplied:=True;FBorderL:=L;FBorderT:=T;FBorderW:=SW;FBorderH:=SH;
      end;
      FBorder.Show(L,T,SW,SH,ControlSuspended);
    end else FBorder.Hide;
  end;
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
  if FBorder<>nil then FBorder.Hide;
  FClickable:=False;if FMainPanel<>nil then FMainPanel.Visible:=False;
  if FForm<>nil then FForm.Hide;
end;
end.
