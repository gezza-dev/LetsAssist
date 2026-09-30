unit MacPermissionsPanel;
{$mode objfpc}{$H+}
interface
uses Classes, ExtCtrls, StdCtrls, Controls, MacScreenCapture, GuiStatusLed;
type
  { Bind the original Lazarus controls; native access remains in the backend. }
  TMacPermissionsPanel=class(TComponent)
  private
    FRead:TReadMacPermissions;
    FOpen:TOpenMacPermissionSettings;
    FShow:TNotifyEvent;
    FTimer:TTimer;
    FWarning:TPanel;
    FConfigure:TButton;
    FStatuses:array[TMacPermission] of TLabel;
    FButtons:array[TMacPermission] of TButton;
    FLeds:array[TMacPermission] of TPaintBox;
    FPainters:array[TMacPermission] of TSmoothStatusLed;
    FHomeControls:array[0..4] of TControl;
    procedure Tick(Sender:TObject);
    procedure OpenClicked(Sender:TObject);
    procedure ShowClicked(Sender:TObject);
  public
    constructor CreateBound(AOwner:TComponent;Read:TReadMacPermissions;
      Open:TOpenMacPermissionSettings;ShowPage:TNotifyEvent);
    destructor Destroy;override;
    procedure Refresh;
  end;
implementation
uses SysUtils, Graphics, LetsAssistStrings, MacGraphicControlHint;
const Prefix:array[TMacPermission] of string=('Accessibility','ScreenRecording','FullDisk');
constructor TMacPermissionsPanel.CreateBound(AOwner:TComponent;Read:TReadMacPermissions;
  Open:TOpenMacPermissionSettings;ShowPage:TNotifyEvent);
var P:TMacPermission;
  function Control(const Name:string):TComponent;
  begin
    Result:=AOwner.FindComponent(Name);
    if not Assigned(Result) then raise Exception.Create('Missing GUI control: '+Name);
  end;
  procedure Text(const Name,Value:string);
  begin
    with Control(Name) as TLabel do begin Caption:=Value;ShowAccelChar:=False;end;
  end;
begin
  inherited Create(AOwner);FRead:=Read;FOpen:=Open;FShow:=ShowPage;
  FWarning:=Control('ReceivePermissionsPanel') as TPanel;
  FConfigure:=Control('ShowPermissionsButton') as TButton;
  FConfigure.Caption:=StrConfigurePermissions;FConfigure.OnClick:=@ShowClicked;
  FHomeControls[0]:=Control('LocalIdLabel') as TControl;
  FHomeControls[1]:=Control('IdField') as TControl;
  FHomeControls[2]:=Control('LocalPasswordLabel') as TControl;
  FHomeControls[3]:=Control('LocalPasswordField') as TControl;
  FHomeControls[4]:=Control('CopyDetailsLabel') as TControl;
  Text('ReceivePermissionsTitle',StrPermissionsRequired);
  Text('ReceivePermissionsMessage',StrPermissionsMessage);
  Text('PermissionsIntro',StrPermissionsIntro);Text('PermissionsHelp',StrPermissionsHelp);
  Text('AccessibilityPermissionTitle',StrAccessibilityPermission);
  Text('AccessibilityPermissionDescription',StrAccessibilityDescription);
  Text('ScreenRecordingPermissionTitle',StrScreenRecordingPermission);
  Text('ScreenRecordingPermissionDescription',StrScreenRecordingDescription);
  Text('FullDiskPermissionTitle',StrFullDiskPermission);
  Text('FullDiskPermissionDescription',StrFullDiskDescription);
  for P:=Low(P) to High(P) do begin
    FStatuses[P]:=Control(Prefix[P]+'PermissionStatus') as TLabel;
    FButtons[P]:=Control(Prefix[P]+'PermissionButton') as TButton;
    FButtons[P].Caption:=StrOpenSystemSettings;FButtons[P].Tag:=Ord(P);
    FButtons[P].OnClick:=@OpenClicked;
    FLeds[P]:=Control(Prefix[P]+'PermissionLed') as TPaintBox;
    FPainters[P]:=TSmoothStatusLed.CreateBound(Self,FLeds[P]);
    TMacGraphicControlHint.CreateBound(Self,FLeds[P]);
  end;
  FTimer:=TTimer.Create(Self);FTimer.Interval:=1000;FTimer.OnTimer:=@Tick;
  Refresh;
end;
destructor TMacPermissionsPanel.Destroy;
var P:TMacPermission;
begin
  if Assigned(FTimer) then FTimer.Enabled:=False;
  if Assigned(Owner) and not (csDestroying in Owner.ComponentState) then begin
    if Assigned(FConfigure) then FConfigure.OnClick:=nil;
    for P:=Low(P) to High(P) do
      if Assigned(FButtons[P]) then FButtons[P].OnClick:=nil;
  end;
  inherited Destroy;
end;
procedure TMacPermissionsPanel.Refresh;
var Snapshot:TMacPermissionsSnapshot;P:TMacPermission;All:Boolean;I:Integer;Status:string;
begin
  try Snapshot:=FRead();except
    for P:=Low(P) to High(P) do Snapshot[P]:=mpsUnknown;
  end;
  All:=True;
  for P:=Low(P) to High(P) do begin
    case Snapshot[P] of
      mpsEnabled:begin Status:=StrPermissionEnabled;FPainters[P].Color:=TColor($63BD48);end;
      mpsDisabled:begin Status:=StrPermissionDisabled;FPainters[P].Color:=TColor($4757D9);end;
      else begin Status:=StrPermissionUnknown;FPainters[P].Color:=clGray;end;
    end;
    FStatuses[P].Caption:=Status;FLeds[P].Hint:=Status;
    All:=All and (Snapshot[P]=mpsEnabled);
  end;
  FWarning.Visible:=not All;
  for I:=Low(FHomeControls) to High(FHomeControls) do FHomeControls[I].Visible:=All;
  if FWarning.Visible then FWarning.BringToFront;
end;
procedure TMacPermissionsPanel.Tick(Sender:TObject);
begin Refresh;end;
procedure TMacPermissionsPanel.OpenClicked(Sender:TObject);
var P:TMacPermission;
begin
  P:=TMacPermission(TButton(Sender).Tag);
  if not FOpen(P) then FStatuses[P].Caption:=StrPermissionOpenFailed;
end;
procedure TMacPermissionsPanel.ShowClicked(Sender:TObject);
begin if Assigned(FShow) then FShow(Self);end;
end.
