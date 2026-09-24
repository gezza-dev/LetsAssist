program LanIdentityTests;
{$mode objfpc}{$H+}
uses {$ifdef unix}cthreads,{$endif} SysUtils,Classes,LetsAssistCrypto,LetsAssistDeviceSigner,LetsAssistRendezvousClient,
 LetsAssistPublicRendezvousCodec,LetsAssistLanIdentity{$ifdef windows},WindowsNetworkAvailability{$endif};
procedure Check(B:Boolean;const M:string);
begin if not B then raise Exception.Create(M);end;
var C:TOpaqueCryptoLibrary;ASigner,BSigner:IRendezvousSigner;
 A,B:TLanIdentity;Secret,Pub,Binding:TBytes;Query,Reply,ID,Other,Tampered:string;I:Integer;
 {$ifdef windows}Monitor:TNetworkAvailabilityMonitor;Started:QWord;Host,Pin:string;Port:Word;{$endif}
begin
 try
 {$ifdef darwin}C:=TOpaqueCryptoLibrary.Create(ParamStr(1));
 {$else}C:=TOpaqueCryptoLibrary.Create(ExtractFilePath(ParamStr(0))+'letsassist_crypto.dll');{$endif}
 try
  CreateDeviceSigningKey(C,Secret,Pub);ASigner:=TLetsAssistDeviceSigner.Create(C,Secret);
  CreateDeviceSigningKey(C,Secret,Pub);BSigner:=TLetsAssistDeviceSigner.Create(C,Secret);SecureClearBytes(Secret);
  SetLength(Binding,32);FillChar(Binding[0],32,$ab);
  ID:=PublicIdentity(C,BSigner.DeviceKey);Other:=PublicIdentity(C,ASigner.DeviceKey);
  A:=TLanIdentity.Create(C,ASigner,BytesHex(Binding));B:=TLanIdentity.Create(C,BSigner,BytesHex(Binding));
  try
   Query:=A.BeginLookup(ID,100);Check(B.Receive(1,Query,100)='','Idle responder advertised');
   B.Port:=48271;Reply:=B.Receive(1,Query,100);Check(Reply<>'','Matching ID did not answer');
   Check(B.Receive(1,StringReplace(Query,ID,Other,[]),100)='','Wrong ID answered');
   Tampered:=StringReplace(Reply,'48271','48272',[]);A.Receive(2,Tampered,150);
   Check(A.FoundPort=0,'Tampered port accepted');
   Tampered:=StringReplace(Reply,BytesHex(Binding),StringOfChar('c',64),[]);A.Receive(2,Tampered,150);
   Check(A.FoundPort=0,'Tampered certificate accepted');
   A.Receive(2,StringOfChar('x',1024),150);A.Receive(2,'LA-ID1|R|bad',150);
   A.Receive(2,Reply,200);Check((A.FoundPort=48271) and (A.FoundAddress=2),'Signed discovery failed');
   Check(LanCertificateMatches(A.FoundFingerprint,Binding),'Correct TLS binding refused');
   Binding[0]:=0;Check(not LanCertificateMatches(A.FoundFingerprint,Binding),'Wrong TLS binding accepted');
   Check(not LanCertificateMatches(A.FoundFingerprint,nil),'Missing TLS binding accepted');
   A.Receive(3,Reply,201);Check(A.FoundAddress=2,'Replay replaced selected endpoint');
   Query:=A.BeginLookup(ID,300);A.Receive(2,Reply,301);Check(A.FoundPort=0,'Old nonce accepted');
   Reply:=B.Receive(1,Query,302);A.Receive(2,Reply,2100);Check(A.FoundPort=0,'Expired lookup accepted');
   Check(not A.Pending(2100),'Timeout remained pending');
   Query:=A.BeginLookup(ID,2200);Reply:=B.Receive(1,Query,2201);A.Cancel;A.Receive(2,Reply,2202);
   Check(A.FoundPort=0,'Cancelled lookup accepted');
   for I:=1 to 30 do B.Receive(1,Query,2203);
   Check(B.Receive(1,Query,2204)='','Response rate limit absent');
   Check(B.Receive(1,Query,8000)<>'','Response rate limit never resets');
   B.Port:=0;Check(B.Receive(1,Query,8001)='','Busy responder advertised');
  finally A.Free;B.Free;end;
  {$ifdef windows}
  Monitor:=TNetworkAvailabilityMonitor.Create(C,ASigner,BytesHex(Binding));
  try
   Monitor.BeginLookup(ID);Started:=GetTickCount64;
   Check(Monitor.Lookup(Host,Pin,Port)=-1,'Worker lookup did not start');
   repeat Sleep(20);I:=Monitor.Lookup(Host,Pin,Port);
     Check(GetTickCount64-Started<4000,'Worker lookup did not expire');until I>=0;
   Check(I=0,'Unexpected random peer');
   Monitor.BeginLookup(ID);Monitor.CancelLookup;
   Check(Monitor.Lookup(Host,Pin,Port)=0,'Worker cancellation failed');
  finally Started:=GetTickCount64;Monitor.Free;end;
  Check(GetTickCount64-Started<2500,'Discovery shutdown blocked');
  {$endif}
  ASigner:=nil;BSigner:=nil;
 finally C.Free;end;
 WriteLn('PASS LAN identity: signed ID, port/certificate integrity, nonce replay/expiry, cancellation, TLS pin, rate limit and listener gating.');
 except on E:Exception do begin WriteLn(E.Message);Halt(1);end;end;
end.
