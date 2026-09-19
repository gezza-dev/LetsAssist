program PublicRendezvousCodecTests;
{$mode objfpc}{$H+}
uses SysUtils,fpjson,jsonparser,LetsAssistCrypto,LetsAssistDeviceSigner,LetsAssistRendezvousClient,LetsAssistPublicRendezvousCodec;
procedure Check(V:Boolean;const Why:string);begin if not V then raise Exception.Create(Why);end;
var C:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;S,B,K:TBytes;P,Q:TPublicPacket;Raw,ID:string;J:TJSONData;Sealed:UTF8String;Rejected:Boolean;
begin
 C:=TOpaqueCryptoLibrary.Create(ExtractFilePath(ParamStr(0))+'letsassist_crypto.dll');
 try
  C.GenerateSigningKey(S,B);Signer:=TLetsAssistDeviceSigner.Create(C,S);SecureClearBytes(S);
  ID:=PublicIdentity(C,Signer.DeviceKey);Check(Length(ID)=12,'Identity must be 12 digits');
  Check(PublicIdentity(C,Signer.DeviceKey)=ID,'Identity unstable');
  P:=Default(TPublicPacket);P.Topic:=PublicTopic(C,ID);P.Attempt:=Signer.FreshNonce;P.Sender:=Signer.DeviceKey;
  P.MessageID:=Signer.FreshNonce;P.Kind:='discover';P.Expires:=PublicSeconds+90;
  Raw:=string(EncodePublicPacket(P,Signer));Check(DecodePublicPacket(C,Raw,P.Topic,Q),'Valid packet rejected');
  Check(Q.Attempt=P.Attempt,'Attempt changed');Check(not DecodePublicPacket(C,Raw,'wrong',Q),'Wrong topic accepted');
  J:=GetJSON(Raw);try TJSONObject(J).Strings['payload']:='changed';Check(not DecodePublicPacket(C,J.AsJSON,P.Topic,Q),'Modified packet accepted');finally J.Free;end;
  P.Expires:=PublicSeconds-1;Raw:=string(EncodePublicPacket(P,Signer));Check(not DecodePublicPacket(C,Raw,P.Topic,Q),'Expired packet accepted');
  P.Expires:=PublicSeconds+500;Raw:=string(EncodePublicPacket(P,Signer));Check(not DecodePublicPacket(C,Raw,P.Topic,Q),'Future packet accepted');
  Check(PublicBinding('Nostr',P.Topic,P.Attempt,'a','b')<>PublicBinding('ntfy',P.Topic,P.Attempt,'a','b'),'Backend not bound');
  K:=C.RandomBytes(LETSASSIST_SESSION_KEY_SIZE);
  Sealed:=SealPublicPayload(C,K,'address 192.0.2.1 1234');
  Check(OpenPublicPayload(C,K,Sealed)='address 192.0.2.1 1234','Encrypted endpoint roundtrip failed');
  K[0]:=K[0] xor 1;Rejected:=False;
  try OpenPublicPayload(C,K,Sealed);except Rejected:=True;end;
  Check(Rejected,'Endpoint accepted with wrong admission key');SecureClearBytes(K);
  WriteLn('PASS public rendezvous: stable identity, signed packet, tamper, topic, expiry, backend binding');
 finally Signer:=nil;C.Free;end;
end.
