unit WindowsLocalAddress;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

{ The address another machine on the same network can reach this one at.

  This is a stepping stone and worth naming as such. Until the overlay network
  is in place, an identity looked up through the rendezvous can only lead to
  whatever address this machine can offer, and that address is useful on the
  same network and useless through anything doing address translation. When
  NetBird arrives the same envelope will carry the overlay address instead,
  and nothing above this has to change - which is why the address is exchanged
  as an envelope rather than by asking the rendezvous, who should never know
  where either peer lives. }

{ The first usable IPv4 address of this machine, or an empty string. }
function LocalIPv4Address: string;

implementation

uses
  WinSock2;

function LocalIPv4Address: string;
var
  Entry: PHostEnt;
  HostName: array[0..255] of AnsiChar;
  Index: Integer;
  Octets: PByte;
  Started: TWSAData;
begin
  Result := '';
  if WSAStartup($0202, Started) <> 0 then
    Exit;
  try
    if gethostname(@HostName[0], Length(HostName)) <> 0 then
      Exit;
    Entry := gethostbyname(@HostName[0]);
    if (Entry = nil) or (Entry^.h_addrtype <> AF_INET) or
      (Entry^.h_addr_list = nil) then
      Exit;
    Index := 0;
    while Entry^.h_addr_list[Index] <> nil do
    begin
      Octets := PByte(Entry^.h_addr_list[Index]);
      { Loopback reaches nobody, and a link-local address means the machine
        never got one from a router - offering either would send the other
        peer somewhere it cannot go. }
      if (Octets[0] <> 127) and
        not ((Octets[0] = 169) and (Octets[1] = 254)) then
      begin
        Result := Format('%d.%d.%d.%d',
          [Octets[0], Octets[1], Octets[2], Octets[3]]);
        Exit;
      end;
      Inc(Index);
    end;
  finally
    WSACleanup;
  end;
end;

end.
