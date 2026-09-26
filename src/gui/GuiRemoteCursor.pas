unit GuiRemoteCursor;
{$mode objfpc}{$H+}
interface
uses Controls, LetsAssistCursorProtocol;
function RemoteCursorToLCL(Shape:TRemoteCursorShape):TCursor;
implementation
function RemoteCursorToLCL(Shape:TRemoteCursorShape):TCursor;
begin
  case Shape of
    rcsIBeam: Result:=crIBeam;
    rcsWait: Result:=crHourGlass;
    rcsCross: Result:=crCross;
    rcsUpArrow: Result:=crUpArrow;
    rcsSizeNWSE: Result:=crSizeNWSE;
    rcsSizeNESW: Result:=crSizeNESW;
    rcsSizeWE: Result:=crSizeWE;
    rcsSizeNS: Result:=crSizeNS;
    rcsSizeAll: Result:=crSize;
    rcsNo: Result:=crNo;
    rcsHand: Result:=crHandPoint;
    rcsAppStarting: Result:=crAppStart;
    else Result:=crArrow;
  end;
end;
end.
