unit LetsAssistOverlayEndpoint;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils;
function ParseOverlayEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
function ParseLocalEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
implementation
uses LetsAssistEndpoint;
function ParseLocalEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
var Endpoint:TRemoteEndpoint;
begin
  Result:=False;Host:='';Port:=0;
  if Copy(Payload,1,8)<>'address ' then Exit;
  { Call only after OpenEndpoint authenticated the envelope and its binding.
    Keep the original Windows endpoint syntax and validation. }
  Endpoint:=ParseRemoteEndpoint(StringReplace(Trim(Copy(string(Payload),9,MaxInt)),
    ' ',':',[]),45820);
  Host:=Endpoint.Host;Port:=Endpoint.Port;Result:=True;
end;
function ParseOverlayEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
var Parts,Octets:TStringList;I,N:Integer;Address:Cardinal;C:Char;
begin
  Result:=False;Host:='';Port:=0;
  if Copy(Payload,1,8)<>'overlay ' then Exit;
  for C in Copy(string(Payload),9,MaxInt) do if not(C in ['0'..'9','.',' ']) then Exit;
  Parts:=TStringList.Create;Octets:=TStringList.Create;
  try
    Parts.Delimiter:=' ';Parts.StrictDelimiter:=True;Parts.DelimitedText:=string(Payload);
    if (Parts.Count<>3) or (Parts[2]<>'45820') then Exit;
    Octets.Delimiter:='.';Octets.StrictDelimiter:=True;Octets.DelimitedText:=Parts[1];
    if Octets.Count<>4 then Exit;
    Address:=0;
    for I:=0 to 3 do begin
      if (Octets[I]='') or (Length(Octets[I])>3) then Exit;
      for C in Octets[I] do if not(C in ['0'..'9']) then Exit;
      if not TryStrToInt(Octets[I],N) or (N<0) or (N>255) or (IntToStr(N)<>Octets[I]) then Exit;
      Address:=(Address shl 8) or Cardinal(N);
    end;
    // NetBird's default CGNAT range and private ranges for custom accounts.
    if not (((Address and $FFC00000)=$64400000) or ((Address and $FF000000)=$0A000000) or
      ((Address and $FFF00000)=$AC100000) or ((Address and $FFFF0000)=$C0A80000)) then Exit;
    Host:=Parts[1];Port:=45820;Result:=True;
  finally Parts.Free;Octets.Free;end;
end;
end.
