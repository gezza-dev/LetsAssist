program MacLanDiscoveryProbe;
{$mode objfpc}{$H+}
uses cthreads, SysUtils, MacNetworkSupport, MacLanDiscovery,
  LetsAssistCrypto,LetsAssistDeviceSigner,LetsAssistRendezvousClient;
var Native:TMacNetworkSupport; C:TOpaqueCryptoLibrary; Signer:IRendezvousSigner;
    D:TMacLanDiscovery; Seed:TBytes; Host,Pin,Failure:string; Port:Word;
    Deadline,Start:QWord; Status:Integer;
begin
  try
    if ParamCount<>2 then raise Exception.Create('Expected runtime directory and peer ID');
    Native:=TMacNetworkSupport.Create(IncludeTrailingPathDelimiter(ParamStr(1))+'libletsassist_network.dylib');
    C:=TOpaqueCryptoLibrary.Create(IncludeTrailingPathDelimiter(ParamStr(1))+'libletsassist_crypto.dylib');
    Seed:=C.RandomBytes(32); Signer:=TLetsAssistDeviceSigner.Create(C,Seed); SecureClearBytes(Seed);
    D:=TMacLanDiscovery.Create(Native,C,Signer,'');
    try
      Sleep(200); D.BeginLookup(ParamStr(2)); Deadline:=GetTickCount64+4000;
      repeat Status:=D.Lookup(Host,Pin,Failure,Port); Sleep(20); until (Status>=0) or (GetTickCount64>=Deadline);
      if Status<>1 then raise Exception.Create('ID lookup failed: '+Failure);
      WriteLn('VERIFIED_ID=',ParamStr(2),' ADDRESS=',Host,' PORT=',Port,' CERTIFICATE_SHA256=',Pin);
      D.BeginLookup('000000000000'); D.CancelLookup;
      if D.Lookup(Host,Pin,Failure,Port)<>0 then raise Exception.Create('Cancel left a stale result');
      Start:=GetTickCount64;
    finally D.Free; end;
    if GetTickCount64-Start>1000 then raise Exception.Create('Discovery shutdown was not bounded');
    Signer:=nil; C.Free; Native.Free;
    WriteLn('PASS: signed real LAN lookup, cancellation and worker shutdown');
  except on E:Exception do begin WriteLn(StdErr,E.Message); Halt(1); end; end;
end.
