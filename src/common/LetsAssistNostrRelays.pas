unit LetsAssistNostrRelays;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils;
const
  PROJECT_NOSTR_RELAYS = 'wss://nos.lol' + #10 +
    'wss://relay.primal.net' + #10 + 'wss://nostr.mom' + #10 +
    'wss://nostr.oxtr.dev' + #10 + 'wss://relay.ditto.pub';
function NormalizeNostrRelays(const Text: string): string;
function LoadNostrRelays(const Path: string; UseDefaults: Boolean = True): string;
function RelayTransportURL(const URL: string): string;
implementation
uses LetsAssistSettingsStore,Sockets;

function NormalizeNostrRelays(const Text: string): string;
var Input, Output: TStringList; S, Authority, Host, Port, Tail, Scheme: string;
  I, J, P, N: Integer; C: Char; IP6:in6_addr;
begin
  Input := TStringList.Create; Output := TStringList.Create;
  try
    Input.Text := Text;
    for I := 0 to Input.Count - 1 do begin
      S := Trim(Input[I]); if S = '' then Continue;
      if Output.Count = 5 then raise EConvertError.Create('Enter no more than five relays.');
      if Length(S)>2048 then raise EConvertError.Create('Relay address is too long.');
      for C in S do if (Ord(C)<=32) or (Ord(C)>=127) or (C in ['#','\']) then
        raise EConvertError.Create('Use an ASCII relay URL without spaces or fragments.');
      if Pos('://',S)=0 then S:='wss://'+S;
      P:=Pos('://',S); Scheme:=LowerCase(Copy(S,1,P-1)); Delete(S,1,P+2);
      if (Scheme<>'wss') and (Scheme<>'ws') then
        raise EConvertError.Create('Relay URLs must use wss:// or ws://.');
      P:=Length(S)+1; for J:=1 to Length(S) do if S[J] in ['/','?'] then begin P:=J;Break;end;
      Authority:=Copy(S,1,P-1); Tail:=Copy(S,P,MaxInt); Host:=Authority; Port:='';
      if (Host='') or (Pos('@',Host)>0) then raise EConvertError.Create('Enter a relay host without embedded credentials.');
      if Host[1]='[' then begin
        P:=Pos(']',Host); if P<4 then raise EConvertError.Create('Invalid IPv6 relay address.');
        Port:=Copy(Host,P+1,MaxInt); Host:=Copy(Host,1,P);
        if not TryStrToHostAddr6(Copy(Host,2,Length(Host)-2),IP6) then raise EConvertError.Create('Invalid IPv6 relay address.');
        for J:=2 to Length(Host)-1 do if not(Host[J] in ['0'..'9','a'..'f','A'..'F',':','.']) then
          raise EConvertError.Create('Invalid IPv6 relay address.');
      end else begin
        P:=Pos(':',Host); if P>0 then begin Port:=Copy(Host,P,MaxInt);Host:=Copy(Host,1,P-1);end;
        for C in Host do if not(C in ['a'..'z','A'..'Z','0'..'9','-','.']) then
          raise EConvertError.Create('Invalid relay host.');
      end;
      if Host='' then raise EConvertError.Create('Enter a relay host.');
      if Host[1]<>'[' then begin
        if (Length(Host)>253) or (Host[1] in ['.','-']) or (Host[Length(Host)] in ['.','-']) or
          (Pos('..',Host)>0) or (Pos('.-',Host)>0) or (Pos('-.',Host)>0) then raise EConvertError.Create('Invalid relay host.');
      end;
      if Port<>'' then begin
        if Port[1]<>':' then raise EConvertError.Create('Invalid relay port.');
        Delete(Port,1,1);
        if Port='' then raise EConvertError.Create('Invalid relay port.');
        for C in Port do if not(C in ['0'..'9']) then raise EConvertError.Create('Invalid relay port.');
        if not TryStrToInt(Port,N) or (N<1) or (N>65535) then raise EConvertError.Create('Relay port must be between 1 and 65535.');
        if ((Scheme='wss') and (N=443)) or ((Scheme='ws') and (N=80)) then Port:='' else Port:=':'+IntToStr(N);
      end;
      if Tail='/' then Tail:='';
      S:=Scheme+'://'+LowerCase(Host)+Port+Tail;
      for J:=0 to Output.Count-1 do if Output[J]=S then raise EConvertError.Create('Remove duplicate relay addresses.');
      Output.Add(S);
    end;
    Result:=TrimRight(Output.Text);
  finally Input.Free;Output.Free;end;
end;

function LoadNostrRelays(const Path: string; UseDefaults: Boolean): string;
var L:TStringList;
begin
  L:=TStringList.Create;
  try ReadSettings(Path,L);Result:=NormalizeNostrRelays(L.Text);finally L.Free;end;
  if UseDefaults and (Result='') then Result:=PROJECT_NOSTR_RELAYS;
end;

function RelayTransportURL(const URL: string): string;
begin
  if Copy(URL,1,6)='wss://' then Result:='https://'+Copy(URL,7,MaxInt)
  else if Copy(URL,1,5)='ws://' then Result:='http://'+Copy(URL,6,MaxInt)
  else raise EConvertError.Create('Invalid relay transport URL');
end;
end.
