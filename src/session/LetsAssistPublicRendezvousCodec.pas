unit LetsAssistPublicRendezvousCodec;
{$mode objfpc}{$H+}
interface
uses SysUtils,fpjson,jsonparser,DateUtils,LetsAssistCrypto,LetsAssistRendezvousClient;
type
  TPublicPacket=record
    Topic,Attempt,Sender,Recipient,MessageID,Kind,Payload,Signature:string;
    Expires:Int64;
    Sequence:Int64;
  end;
function PublicIdentity(C:TOpaqueCryptoLibrary;const PublicKey:string):string;
function PublicHash(C:TOpaqueCryptoLibrary;const Text:string):string;
function PublicTopic(C:TOpaqueCryptoLibrary;const ID:string):string;
function PublicCanonical(const P:TPublicPacket):UTF8String;
function EncodePublicPacket(const P:TPublicPacket;Signer:IRendezvousSigner):UTF8String;
function DecodePublicPacket(C:TOpaqueCryptoLibrary;const Raw,Topic:string;out P:TPublicPacket):Boolean;
function PublicBinding(const Backend,Topic,Attempt,Receiver,Assistant:string):string;
function PublicSeconds:Int64;
function BytesHex(const B:TBytes):string;
function CryptoJSON(C:TOpaqueCryptoLibrary;Request:TJSONObject):TJSONObject;
function SealPublicPayload(C:TOpaqueCryptoLibrary;const Key:TBytes;const Plain:UTF8String):UTF8String;
function OpenPublicPayload(C:TOpaqueCryptoLibrary;const Key:TBytes;const Sealed:UTF8String):UTF8String;
implementation
function TextBytes(const S:UTF8String):TBytes;
begin SetLength(Result,Length(S));if Length(S)>0 then Move(S[1],Result[0],Length(S));end;
function SealPublicPayload(C:TOpaqueCryptoLibrary;const Key:TBytes;const Plain:UTF8String):UTF8String;
var K,B:TBytes;
begin
 if Length(Key)<>LETSASSIST_SESSION_KEY_SIZE then raise Exception.Create('Rendezvous payload requires authenticated session');
 K:=C.DeriveKey(Key,'public-rendezvous/payload/v1');
 try B:=C.Seal(K,TextBytes('LetsAssist rendezvous endpoint v1'),TextBytes(Plain));Result:=UTF8String('sealed '+BytesToBase64(B));finally SecureClearBytes(K);SecureClearBytes(B);end;
end;
function OpenPublicPayload(C:TOpaqueCryptoLibrary;const Key:TBytes;const Sealed:UTF8String):UTF8String;
var K,B:TBytes;
begin
 if (Length(Key)<>LETSASSIST_SESSION_KEY_SIZE) or (Copy(Sealed,1,7)<>'sealed ') then raise Exception.Create('Unauthenticated rendezvous payload');
 K:=C.DeriveKey(Key,'public-rendezvous/payload/v1');
 try B:=C.Open(K,TextBytes('LetsAssist rendezvous endpoint v1'),Base64ToBytes(Copy(string(Sealed),8,MaxInt)));
  SetLength(Result,Length(B));if Length(B)>0 then Move(B[0],Result[1],Length(B));
 finally SecureClearBytes(K);SecureClearBytes(B);end;
end;
function PublicSeconds:Int64;
begin Result:=DateTimeToUnix(LocalTimeToUniversal(Now));end;
function BytesHex(const B:TBytes):string;
var X:Byte;
begin Result:='';for X in B do Result:=Result+LowerCase(IntToHex(X,2));end;
function CryptoJSON(C:TOpaqueCryptoLibrary;Request:TJSONObject):TJSONObject;
var D:TJSONData;
begin
 try D:=GetJSON(string(C.RendezvousTransform(UTF8String(Request.AsJSON))));
 finally Request.Free;end;
 if not (D is TJSONObject) then begin D.Free;raise Exception.Create('Invalid native rendezvous result');end;
 Result:=TJSONObject(D);
end;
function PublicIdentity(C:TOpaqueCryptoLibrary;const PublicKey:string):string;
var D:TJSONObject;
begin D:=CryptoJSON(C,TJSONObject.Create(['op','identity','public',BytesHex(Base64ToBytes(PublicKey))]));
 try Result:=D.Get('id','');finally D.Free;end;end;
function PublicHash(C:TOpaqueCryptoLibrary;const Text:string):string;
var D:TJSONObject;
begin D:=CryptoJSON(C,TJSONObject.Create(['op','hash','text',Text]));try Result:=D.Get('hex','');finally D.Free;end;end;
function PublicTopic(C:TOpaqueCryptoLibrary;const ID:string):string;
begin Result:=PublicHash(C,'LetsAssist/public-rendezvous/lookup/v1'+#0+DigitsOnly(ID));end;
function PublicCanonical(const P:TPublicPacket):UTF8String;
var A:TJSONArray;
begin A:=TJSONArray.Create(['LetsAssist/public-rendezvous/packet/v1',P.Topic,P.Attempt,P.Sender,P.Recipient,P.MessageID,P.Kind,P.Expires,P.Sequence,P.Payload]);
 try Result:=UTF8String(A.AsJSON);finally A.Free;end;end;
function EncodePublicPacket(const P:TPublicPacket;Signer:IRendezvousSigner):UTF8String;
var D:TJSONObject;
begin
 D:=TJSONObject.Create(['v',1,'topic',P.Topic,'attempt',P.Attempt,'sender',P.Sender,'to',P.Recipient,'mid',P.MessageID,'kind',P.Kind,'expires',P.Expires,'seq',P.Sequence,'payload',P.Payload,'sig',Signer.SignStatement(PublicCanonical(P))]);
 try Result:=UTF8String(D.AsJSON);if Length(Result)>4096 then raise Exception.Create('Rendezvous envelope exceeds 4096 bytes');finally D.Free;end;
end;
function DecodePublicPacket(C:TOpaqueCryptoLibrary;const Raw,Topic:string;out P:TPublicPacket):Boolean;
var D:TJSONData;O:TJSONObject;S:UTF8String;B:TBytes;N:Int64;
begin
 Result:=False;P:=Default(TPublicPacket);D:=nil;
 if (Length(Raw)>4096) or (Length(Raw)=0) then Exit;
 try
  try
   D:=GetJSON(Raw);if not(D is TJSONObject) then Exit;O:=TJSONObject(D);
   if (O.Count<>11) or (O.Get('v',0)<>1) then Exit;
   P.Topic:=O.Get('topic','');P.Attempt:=O.Get('attempt','');P.Sender:=O.Get('sender','');
   P.Recipient:=O.Get('to','');P.MessageID:=O.Get('mid','');P.Kind:=O.Get('kind','');
   P.Expires:=O.Get('expires',Int64(0));P.Payload:=O.Get('payload','');P.Signature:=O.Get('sig','');N:=PublicSeconds;
   P.Sequence:=O.Get('seq',Int64(-1));if (P.Sequence<0) or (P.Sequence>1000000) then Exit;
   if (P.Kind='data') and (P.Sequence=0) then Exit;
   if (P.Topic<>Topic) or (P.Expires<=N) or (P.Expires>N+100) or
      (Length(Base64ToBytes(P.Attempt))<>16) or (Length(Base64ToBytes(P.MessageID))<>16) or
      (Length(Base64ToBytes(P.Sender))<>32) or ((P.Recipient<>'') and (Length(Base64ToBytes(P.Recipient))<>32)) then Exit;
   if (P.Kind<>'discover') and (P.Kind<>'ready') and (P.Kind<>'data') and (P.Kind<>'ack') and (P.Kind<>'bye') and (P.Kind<>'select') and (P.Kind<>'selected') then Exit;
   S:=PublicCanonical(P);SetLength(B,Length(S));if Length(S)>0 then Move(S[1],B[0],Length(S));
   Result:=C.VerifySignature(Base64ToBytes(P.Sender),B,Base64ToBytes(P.Signature));
  except Result:=False;end;
 finally D.Free;end;
end;
function PublicBinding(const Backend,Topic,Attempt,Receiver,Assistant:string):string;
var A:TJSONArray;
begin A:=TJSONArray.Create(['LetsAssist/public-rendezvous/admission/v1',Backend,Topic,Attempt,Receiver,Assistant]);try Result:=A.AsJSON;finally A.Free;end;end;
end.
