program LanDiscoveryTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistLanDiscovery;
procedure Check(B: Boolean; const S: string);
begin if not B then raise Exception.Create(S); end;
var A, B: TLanDiscovery; IA, IB: TLanInterfaces;
  Hello, Query, Answer, OldAnswer: string; I: Integer;
const IP_A = $0101A8C0; IP_B = $0201A8C0; IP_OTHER = $020214AC;
begin
  A := TLanDiscovery.Create; B := TLanDiscovery.Create;
  try
    SetLength(IA, 1); SetLength(IB, 1);
    IA[0].Address := IP_A; IA[0].Mask := $00FFFFFF;
    IB[0].Address := IP_B; IB[0].Mask := $00FFFFFF;
    A.BeginRound(IA); Hello := B.BeginRound(IB);
    Check(not A.Available(100), 'Empty LAN was available');
    Check(A.Receive(IP_A, Hello, 100) = '', 'Same computer counted as a peer');
    Check(A.Receive(IP_OTHER, Hello, 100) = '', 'Other subnet counted as a peer');
    Check(A.Receive($FF01A8C0, Hello, 100) = '', 'Broadcast address admitted');
    Query := A.Receive(IP_B, Hello, 100);
    Check((Query <> '') and not A.Available(100), 'Announcement bypassed confirmation');
    Answer := B.Receive(IP_A, Query, 100);
    Check(Answer <> '', 'Direct challenge got no response');
    A.Receive($0301A8C0, Answer, 100);
    Check(not A.Available(100), 'Unsolicited response accepted');
    A.Receive(IP_B, Answer, 100);
    Check(A.Available(101), 'Confirmed peer not available');
    A.Receive(IP_B, Answer, 12099);
    Check(not A.Available(12100), 'Replayed response renewed presence');
    OldAnswer := Answer;
    A.BeginRound(IA);
    A.Receive(IP_B, OldAnswer, 12101);
    Check(not A.Available(12101), 'Previous challenge accepted');
    Query := A.Receive(IP_B, Hello, 12102);
    Answer := B.Receive(IP_A, Query, 12102);
    A.Receive(IP_B, Answer, 12102);
    Check(A.Available(12103), 'Fresh confirmation failed');
    IA[0].Address := IP_OTHER;
    A.BeginRound(IA);
    Check(not A.Available(12104), 'Old LAN survived hotspot change');
    for I := 0 to 256 do
      Check(A.Receive(IP_B, StringOfChar('x', I), 13000) = '', 'Malformed data accepted');
    WriteLn('PASS LAN discovery: confirmation, same-host/subnet filtering, expiry, replay, network change and malformed messages.');
  finally A.Free; B.Free; end;
end.