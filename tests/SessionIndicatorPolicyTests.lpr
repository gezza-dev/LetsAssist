program SessionIndicatorPolicyTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistSessionIndicator;
type TIndicator=class(TSessionIndicator)
  Visible,Control:Boolean;
  procedure Show(ControlActive:Boolean);override;
  procedure Hide;override;
end;
procedure TIndicator.Show(ControlActive:Boolean);
begin Visible:=True;Control:=ControlActive;end;
procedure TIndicator.Hide;
begin Visible:=False;end;
procedure Check(Value:Boolean;const Message:string);
begin if not Value then raise Exception.Create(Message);end;
var I:TIndicator;Receiver,Ready,Control:Boolean;X,Y:Integer;
begin
  I:=TIndicator.Create;
  try
    for Receiver:=False to True do for Ready:=False to True do for Control:=False to True do begin
      I.Update(Receiver,Ready,Control);
      Check(I.Visible=(Receiver and Ready),'Wrong live session visibility');
      if I.Visible then Check(I.Control=Control,'Wrong view/control state');
    end;
    I.Update(True,True,False,True);
    Check(I.Visible and I.ControlSuspended and not I.Control,'Suspended indicator state');
    I.Update(True,True,True);Check(not I.ControlSuspended,'Resume retained suspension');
    I.Update(True,True,True);I.Update(True,False,False);
    Check(not I.Visible,'Disconnected indicator survived');
    I.Update(True,True,False);Check(I.Visible and not I.Control,'View-only reconnect');
    I.Update(False,True,True);Check(not I.Visible,'Assistant indicator visible');
    SessionIndicatorPosition(1920,360,8,X,Y);Check((X=780) and (Y=8),'Windows geometry regression');
    SessionIndicatorPosition(1200,301,8,X,Y);Check((X=449) and (Y=8),'Portrait centering');
    try SessionIndicatorPosition(100,101,8,X,Y);raise Exception.Create('Invalid layout accepted');
    except on E:EArgumentOutOfRangeException do ;end;
    WriteLn('PASS shared session indicator: role/readiness/control, disconnect/reconnect, original placement and invalid bounds');
  finally I.Free;end;
end.
