unit LetsAssistLanIdentity;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,LetsAssistCrypto,LetsAssistRendezvousClient;
const LAN_ID_PREFIX='LA-ID1|'; LAN_ID_TIMEOUT=1800;
function LanCertificateMatches(const Pin:string;const Binding:TBytes):Boolean;
type
  TLanIdentity = class
  private
    FCrypto:TOpaqueCryptoLibrary;
    FSigner:IRendezvousSigner;
    FID,FFingerprint,FTarget,FNonce,FRequest:string;
    FDeadline,FRateTick:QWord;
    FReplies,FChecks:Integer;
  public
    Port:Word;
    FoundPort:Word;
    FoundAddress:Cardinal;
    FoundFingerprint:string;
    constructor Create(C:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;const Fingerprint:string);
    function BeginLookup(const ID:string;Now:QWord):string;
    function Pending(Now:QWord):Boolean;
    function Receive(Address:Cardinal;const Packet:string;Now:QWord):string;
    procedure Cancel;
  end;
implementation
uses LetsAssistPublicRendezvousCodec;
function LanCertificateMatches(const Pin:string;const Binding:TBytes):Boolean;
begin Result:=(Length(Pin)=64) and (Length(Binding)=32) and SameText(Pin,BytesHex(Binding));end;
function IsHex(const S:string;N:Integer):Boolean;
var C:Char;
begin
 Result:=False;if Length(S)<>N then Exit;
 for C in S do if not(C in ['0'..'9','a'..'f','A'..'F']) then Exit;
 Result:=True;
end;
function RawBytes(const S:string):TBytes;
begin SetLength(Result,Length(S));if Length(S)>0 then Move(S[1],Result[0],Length(S));end;
constructor TLanIdentity.Create(C:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;const Fingerprint:string);
begin
 inherited Create;FCrypto:=C;FSigner:=Signer;FFingerprint:=LowerCase(Fingerprint);
 FID:=PublicIdentity(C,Signer.DeviceKey);
end;
procedure TLanIdentity.Cancel;
begin FDeadline:=0;FNonce:='';FRequest:='';FoundPort:=0;FoundAddress:=0;FoundFingerprint:='';end;
function TLanIdentity.BeginLookup(const ID:string;Now:QWord):string;
var G:TGUID;
begin
 Cancel;FTarget:=DigitsOnly(ID);if Length(FTarget)<>12 then raise EConvertError.Create('Expected a 12-digit ID');
 if CreateGUID(G)<>0 then raise Exception.Create('LAN nonce unavailable');
 FNonce:=StringReplace(StringReplace(StringReplace(GUIDToString(G),'{','',[]),'}','',[]),'-','',[rfReplaceAll]);
 FDeadline:=Now+LAN_ID_TIMEOUT;FChecks:=0;
 FRequest:=LAN_ID_PREFIX+'Q|'+FTarget+'|'+FNonce;Result:=FRequest;
end;
function TLanIdentity.Pending(Now:QWord):Boolean;
begin Result:=(FDeadline>Now) and (FNonce<>'') and (FoundPort=0);end;
function TLanIdentity.Receive(Address:Cardinal;const Packet:string;Now:QWord):string;
var L:TStringList;Statement:string;P:Integer;
begin
 Result:='';if (Length(Packet)>512) or (Copy(Packet,1,7)<>LAN_ID_PREFIX) then Exit;
 L:=TStringList.Create;
 try
  try
   L.StrictDelimiter:=True;L.Delimiter:='|';L.QuoteChar:=#0;L.DelimitedText:=Packet;
   if (L.Count=4) and (L[1]='Q') and (L[2]=FID) and IsHex(L[3],32) and
      (Port>0) and IsHex(FFingerprint,64) then begin
    if Now>=FRateTick then begin FRateTick:=Now+5000;FReplies:=0;end;
    if FReplies>=16 then Exit;Inc(FReplies);
    Statement:=LAN_ID_PREFIX+'R|'+FID+'|'+L[3]+'|'+FSigner.DeviceKey+'|'+IntToStr(Port)+'|'+FFingerprint;
    Result:=Statement+'|'+FSigner.SignStatement(UTF8String(Statement));
   end else if (L.Count=8) and (L[1]='R') and Pending(Now) and
     (L[2]=FTarget) and (L[3]=FNonce) and IsHex(L[6],64) then begin
    if (FChecks>=32) or not TryStrToInt(L[5],P) or (P<1) or (P>65535) then Exit;
    Inc(FChecks);if (Length(Base64ToBytes(L[4]))<>32) or (Length(Base64ToBytes(L[7]))<>64) then Exit;
    if PublicIdentity(FCrypto,L[4])<>FTarget then Exit;
    Statement:=Copy(Packet,1,Length(Packet)-Length(L[7])-1);
    if not FCrypto.VerifySignature(Base64ToBytes(L[4]),RawBytes(Statement),Base64ToBytes(L[7])) then Exit;
    FoundAddress:=Address;FoundPort:=P;FoundFingerprint:=LowerCase(L[6]);FDeadline:=0;
   end;
  except Result:='';end;
 finally L.Free;end;
end;
end.
