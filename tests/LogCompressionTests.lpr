program LogCompressionTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistLogCompression;
procedure Check(B:Boolean; const S:string);
begin if not B then raise Exception.Create(S);end;
procedure Reject(const Data:RawByteString; N:Integer);
var Failed:Boolean;
begin
  Failed:=False;try DecompressLogBlock(Data,N);except on Exception do Failed:=True;end;
  Check(Failed,'Invalid compressed block accepted');
end;
var Raw,P,B:RawByteString; I:Integer;
begin
  try
    Raw:=StringOfChar('x',8192);P:=CompressLogBlock(Raw);
    Check(DecompressLogBlock(P,8192)=Raw,'Full block differs');
    Reject(P,8193);Reject(P,0);Reject(P,8191);Reject(P,100);
    Reject(Copy(P,1,Length(P)-1),8192);Reject(P+'trailing',8192);
    B:=P;B[Length(B)]:=AnsiChar(Byte(B[Length(B)]) xor 1);Reject(B,8192);
    Reject('',1);Reject(StringOfChar('x',769),1);
    for I:=0 to 255 do Raw[I+1]:=AnsiChar(I);
    P:=CompressLogBlock(Raw);Check(DecompressLogBlock(P,8192)=Raw,'Binary bytes differ');
    WriteLn('Log compression: binary roundtrip, exact length, checksum, truncation, trailing bytes and bounded expansion: OK');
  except on E:Exception do begin WriteLn(E.Message);Halt(1);end;end;
end.
