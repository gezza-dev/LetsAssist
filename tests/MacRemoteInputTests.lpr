program MacRemoteInputTests;
{$mode objfpc}{$H+}{$codepage utf8}
uses {$IFDEF LINUX}cwstring,{$ENDIF} SysUtils, Types, MacRemoteInput, LetsAssistRemoteInputIntf, LetsAssistInputProtocol;
type
  TProbe=class
    Events: array of TRemoteInputEvent;
    procedure Receive(const E: TRemoteInputEvent);
  end;
procedure TProbe.Receive(const E: TRemoteInputEvent);
begin
  ValidateRemoteInputEvent(E);
  SetLength(Events,Length(Events)+1); Events[High(Events)]:=E;
end;
procedure Check(Value: Boolean; const Message: string);
begin if not Value then raise Exception.Create(Message); end;
var Input: TMacRemoteInput; Probe: TProbe; N: Integer; X,Y: Word;
begin
  Input:=TMacRemoteInput.Create; Probe:=TProbe.Create;
  try
    Input.OnInput:=@Probe.Receive;
    Input.Capture; Input.PointerMove(1,2); Input.KeyDown($41,False,False,False,False); Input.Text('a');
    Check(Length(Probe.Events)=0,'Input without permission');
    Input.SetPermission(True); Input.PointerMove(1,2);
    Check(Length(Probe.Events)=0,'Input without click capture');
    Input.Capture;
    Input.KeyDown($41,False,False,False,False); Input.Text('à😀');
    Check((Length(Probe.Events)=2) and (Probe.Events[0].CodePoint=$E0) and
      (Probe.Events[1].CodePoint=$1F600),'Unicode/accent/supplementary-plane text');
    {$IFDEF LINUX}Input.KeyDown($45,False,False,False,False);{$ELSE}
    Input.KeyDown($45,False,False,True,False);{$ENDIF} Input.Text('é');
    Check((Length(Probe.Events)=3) and (Probe.Events[2].CodePoint=$E9),'Option composition must not send Alt');
    Input.KeyDown($41,True,False,False,False); Input.Text('a');
    Check((Length(Probe.Events)=5) and (Probe.Events[3].HidUsageId=224) and
      (Probe.Events[4].HidUsageId=4),'Control+A shortcut duplicated as text');
    Input.KeyUp($11,False,False,False); Input.KeyUp($41,False,False,False);
    Check((Length(Probe.Events)=7) and (Probe.Events[6].HidUsageId=4) and
      (Probe.Events[6].Action=riaRelease),'Shortcut release after modifier release was lost');
    Input.KeyDown($25,False,True,False,False);
    Input.PointerButton(rpbLeft,True,False,True,False); N:=Length(Probe.Events);
    Input.Release;
    Check((Length(Probe.Events)=N+3) and not Input.Captured,'Focus loss did not release key/button/shift');
    N:=Length(Probe.Events); Input.Release; Check(Length(Probe.Events)=N,'Duplicate release');
    Input.Capture; Input.KeyDown($09,False,False,False,False);
    Input.SetPermission(False); N:=Length(Probe.Events); Input.Release;
    Check(Length(Probe.Events)=N,'Sending after revocation');
    Input.SetPermission(True); Input.Capture;
    Input.KeyDown($1B,True,True,False,False);
    Check(not Input.Captured,'Local escape failed');
    Input.Capture; Input.KeyDown($5B,False,False,False,True);
    Check(not Input.Captured,'Command not kept local');
    Check(not NormalizeMacImagePoint(Rect(0,50,800,500),400,49,X,Y),'Letterbox accepted');
    Check(NormalizeMacImagePoint(Rect(0,50,800,500),0,50,X,Y) and (X=0) and (Y=0),'Top left');
    Check(NormalizeMacImagePoint(Rect(0,50,800,500),799,499,X,Y) and (X=65535) and (Y=65535),'Bottom right');
    Check(not NormalizeMacImagePoint(Rect(0,0,1,1),0,0,X,Y),'Degenerate rectangle');
    {$IFDEF LINUX}
    Probe.Events:=nil;Input.Capture;
    Input.KeyDown($46,False,False,True,False);Input.Text('f');
    Check((Length(Probe.Events)=2) and (Probe.Events[0].HidUsageId=226) and
      (Probe.Events[1].HidUsageId=9),'Linux Alt+F must be a physical shortcut');
    Input.KeyUp($46,False,False,False);
    Check((Length(Probe.Events)=4) and (Probe.Events[3].Action=riaRelease),'Linux Alt shortcut release');
    Probe.Events:=nil;
    Input.KeyDown($A5,False,False,False,False);Input.KeyDown($C0,False,False,False,False);Input.Text('@#');
    Input.KeyUp($C0,False,False,False);Input.KeyUp($A5,False,False,False);
    Check((Length(Probe.Events)=2) and (Probe.Events[0].Kind=riekText) and
      (Probe.Events[0].CodePoint=64) and (Probe.Events[1].CodePoint=35),
      'Qt/Wayland composed AltGr symbols must travel as text without shortcut modifiers');
    {$ENDIF}
    WriteLn('PASS: permission/capture gates, Unicode, Option composition, shortcuts, release ordering, revocation, local escape and letterbox coordinates');
  finally Input.Free; Probe.Free; end;
end.
