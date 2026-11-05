program MacNetworkTests;
{$mode objfpc}{$H+}
uses cthreads,SysUtils,Sockets,
  {$ifdef linux}LetsAssistPosixNetwork,LetsAssistPosixLanDiscovery,{$else}MacNetworkSupport,MacLanDiscovery,{$endif}LetsAssistCrypto,
  LetsAssistDeviceSigner,LetsAssistRendezvousClient,LetsAssistIdentityDial;
{$ifdef linux}
type TMacNetworkSupport=TPosixNetworkSupport; TMacLanDiscovery=TPosixLanDiscovery;
{$endif}
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail); end;
var N:TMacNetworkSupport; A,B,R:LongInt; IP:in_addr; Source:Cardinal; Port:Word;
    Data,Received:string; Buffer:array[0..63] of Char; Deadline,Start:QWord;
    C:TOpaqueCryptoLibrary; Seed:TBytes; S:IRendezvousSigner; D:TMacLanDiscovery;
    Host,Pin,Failure:string;
    Flow:TIdentityDial;Endpoint:TIdentityDialEndpoint;Outcome:TIdentityDialResult;
begin
  try
    N:=TMacNetworkSupport.Create(IncludeTrailingPathDelimiter(ParamStr(1))+{$ifdef linux}'libletsassist_network.so'{$else}'libletsassist_network.dylib'{$endif});
    try
      A:=N.OpenSocket(45995); Check(A>=0,'First socket bind failed');
      try
        R:=N.OpenSocket(45995); if R>=0 then N.CloseSocket(R);
        Check(R<0,'Port conflict was not reported');
        B:=N.OpenSocket(45996); Check(B>=0,'Second socket bind failed');
        try
          IP:=StrToNetAddr('127.0.0.1'); Data:='LAN native ABI test';
          Check(N.Send(A,IP.s_addr,45996,PChar(Data),Length(Data))=Length(Data),'Native send failed');
          Deadline:=GetTickCount64+1000;
          repeat R:=N.Receive(B,@Source,@Port,@Buffer[0],SizeOf(Buffer)); Sleep(5);
          until (R<>0) or (GetTickCount64>=Deadline);
          Check((R=Length(Data)) and (Port=45995) and (Source=IP.s_addr),'Native receive ABI');
          SetString(Received,@Buffer[0],R); Check(Received=Data,'Native datagram changed');
          Check(N.Receive(B,@Source,@Port,@Buffer[0],SizeOf(Buffer))=0,'Receive blocked or retained data');
        finally N.CloseSocket(B); end;
      finally N.CloseSocket(A); end;
      C:=TOpaqueCryptoLibrary.Create(IncludeTrailingPathDelimiter(ParamStr(1))+{$ifdef linux}'libletsassist_crypto.so'{$else}'libletsassist_crypto.dylib'{$endif});
      try
        Seed:=C.RandomBytes(32); S:=TLetsAssistDeviceSigner.Create(C,Seed); SecureClearBytes(Seed);
        D:=TMacLanDiscovery.Create(N,C,S,'');
        try
          Sleep(150);
          D.BeginLookup('000000000000'); Deadline:=GetTickCount64+3500;
          repeat R:=D.Lookup(Host,Pin,Failure,Port); Sleep(20);
          until (R>=0) or (GetTickCount64>=Deadline);
          Check(R=0,'Unknown ID did not time out');
          D.BeginLookup('000000000000'); D.CancelLookup;
          Check(D.Lookup(Host,Pin,Failure,Port)=0,'Cancel retained a lookup');
          Flow:=TIdentityDial.Create;
          try
            Check(Flow.Start('000000000000',D)=idrWaiting,'Shared flow did not start native lookup');
            Deadline:=GetTickCount64+3500;
            repeat
              Outcome:=Flow.Poll(True,Endpoint);Sleep(20);
            until (Outcome<>idrWaiting) or (GetTickCount64>=Deadline);
            Check(Outcome=idrPublic,'Native LAN timeout did not select public fallback');
            Flow.Start('000000000000',D);Flow.Cancel;
            Check(D.Lookup(Host,Pin,Failure,Port)=0,'Shared cancel did not reach native worker');
            Check(Flow.Poll(True,Endpoint)=idrNone,'Shared cancel caused public fallback');
          finally Flow.Free;end;
          D.BeginLookup('000000000000'); Start:=GetTickCount64;
        finally D.Free; end;
        Check(GetTickCount64-Start<1000,'Worker did not stop promptly during lookup');
        S:=nil;
      finally C.Free; end;
    finally N.Free; end;
    WriteLn('PASS: POSIX UDP ABI, port conflict, unknown ID timeout, shared dial fallback/cancellation and bounded worker shutdown');
  except on E:Exception do begin WriteLn(StdErr,E.Message); Halt(1); end; end;
end.
