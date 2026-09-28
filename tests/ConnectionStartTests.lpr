program ConnectionStartTests;
{$mode objfpc}{$H+}
uses SysUtils,GuiConnectionStart,LetsAssistSession,LetsAssistIdentityDial;
type THarness=class
  Steps:string;StopAt:Integer;
  function Act(Action:TConnectionStartAction;const Plan:TConnectionPlan):Boolean;
end;
function THarness.Act(Action:TConnectionStartAction;const Plan:TConnectionPlan):Boolean;
begin Steps:=Steps+IntToStr(Ord(Action));Result:=Ord(Action)<>StopAt;end;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
var A:TConnectionAvailability;P:TConnectionPlan;Problem:string;H:THarness;I:Integer;
begin
  A:=Default(TConnectionAvailability);A.HasSession:=True;A.State:=ssListening;
  H:=THarness.Create;H.StopAt:=-1;
  try
    Check(ConnectionAvailable(A),'idle receiver must allow connect');
    Check(not PrepareConnection('','049443012253',A,P,Problem),'empty accepted');
    Check(not PrepareConnection('049 443 012 253','049443012253',A,P,Problem),'own ID accepted');
    Check(not PrepareConnection('127.0.0.1:99999','',A,P,Problem),'bad port accepted');
    Check(PrepareConnection(' 192.0.2.24:45999 ','',A,P,Problem),'address rejected');
    Check((P.Endpoint.Host='192.0.2.24') and (P.Endpoint.Port=45999),'address changed');
    StartConnection(P,@H.Act);Check(H.Steps='0123','address ordering');
    Check(PrepareConnection('733170425660','049443012253',A,P,Problem),'ID rejected');
    H.Steps:='';StartConnection(P,@H.Act);Check(H.Steps='0124','identity ordering');
    for I:=0 to 2 do begin
      H.StopAt:=I;H.Steps:='';StartConnection(P,@H.Act);
      Check(Length(H.Steps)=I+1,'continued after deferred/failed preparation');
    end;
    for I:=0 to 4 do begin
      A.ProxyBlocked:=I=0;A.LookupPending:=I=1;A.OperationPending:=I=2;
      A.Closing:=I=3;A.HasSession:=I<>4;
      Check(not ConnectionAvailable(A),'busy control enabled');
      Check(not PrepareConnection('733170425660','',A,P,Problem),'busy connect accepted');
    end;
    A:=Default(TConnectionAvailability);A.HasSession:=True;A.State:=ssListening;
    Check(LanAdvertisementAllowed(A,False,False),'listening not advertised');
    Check(not LanAdvertisementAllowed(A,True,False),'proxy advertised');
    Check(not LanAdvertisementAllowed(A,False,True),'assistant advertised');
    A.LookupPending:=True;
    Check(LanLookupAllowed(A,False),'pending lookup prevented from polling');
    Check(not LanAdvertisementAllowed(A,False,False),'pending dial advertised');
    A.OperationPending:=True;Check(not LanLookupAllowed(A,False),'incoming session ignored');
    A.OperationPending:=False;A.State:=ssReady;
    Check(not LanLookupAllowed(A,False),'ready session allowed new dial');
    WriteLn('PASS connection validation, ordered preparation, deferred receiver, busy guards and LAN/proxy policy');
  finally H.Free;end;
end.
