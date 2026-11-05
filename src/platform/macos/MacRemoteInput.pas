unit MacRemoteInput;
{$mode objfpc}{$H+}
interface
uses Types,LetsAssistLclRemoteInput;
type
  TMacInputEvent=TLclInputEvent;
  TMacRemoteInput=TLclRemoteInput;
function NormalizeMacImagePoint(const Display:TRect;X,Y:Integer;out NX,NY:Word):Boolean;
implementation
function NormalizeMacImagePoint(const Display:TRect;X,Y:Integer;out NX,NY:Word):Boolean;
begin Result:=NormalizeLclImagePoint(Display,X,Y,NX,NY);end;
end.
