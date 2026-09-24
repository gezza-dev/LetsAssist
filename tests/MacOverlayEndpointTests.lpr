program MacOverlayEndpointTests;
{$mode objfpc}{$H+}
uses cthreads,SysUtils,MacInternetSession;
var Host,Value:string;Port:Word;
procedure Check(V:Boolean;const Why:string);
begin if not V then raise Exception.Create(Why);end;
begin
  try
    for Value in ['overlay 100.64.0.2 45820','overlay 100.127.255.254 45820',
      'overlay 10.0.0.1 45820','overlay 172.16.0.1 45820','overlay 192.168.1.1 45820'] do
      Check(ParseMacOverlayEndpoint(UTF8String(Value),Host,Port) and (Port=45820),'Valid private overlay address rejected');
    for Value in ['address 100.64.0.2 45820','overlay localhost 45820','overlay "100.64.0.2" 45820','overlay 127.0.0.1 45820',
      'overlay 169.254.1.1 45820','overlay 8.8.8.8 45820','overlay 100.128.0.1 45820',
      'overlay 172.32.0.1 45820','overlay 100.064.0.2 45820','overlay 100.64.0.2 -1',
      'overlay 100.64.0.2 65536','overlay 100.64.0.2 45820 extra','overlay 100.64.0.2 45820'+#10] do
      Check(not ParseMacOverlayEndpoint(UTF8String(Value),Host,Port),'Unsafe overlay endpoint accepted');
    WriteLn('PASS: overlay private IPv4 ranges, exact port, no hostnames/loopback/public/ambiguous endpoints');
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
