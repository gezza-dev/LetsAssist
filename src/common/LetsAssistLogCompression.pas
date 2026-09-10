unit LetsAssistLogCompression;
{$mode objfpc}{$H+}
interface
const LOG_COMPRESSED_MAX_RAW = 8192;
function CompressLogBlock(const Raw: RawByteString): RawByteString;
function DecompressLogBlock(const PackedData: RawByteString; Expected: Integer): RawByteString;
implementation
uses SysUtils, PasZLib;
function CompressLogBlock(const Raw: RawByteString): RawByteString;
var N: Cardinal;
begin
  if (Length(Raw)=0) or (Length(Raw)>LOG_COMPRESSED_MAX_RAW) then
    raise Exception.Create('Invalid raw log block size');
  N:=Length(Raw)+256;SetLength(Result,N);
  if compress2(PChar(Result),N,PChar(Raw),Length(Raw),Z_BEST_SPEED)<>Z_OK then
    raise Exception.Create('Log compression failed');
  SetLength(Result,N);
end;
function DecompressLogBlock(const PackedData: RawByteString; Expected: Integer): RawByteString;
var Z: TZStream; Status: Integer;
begin
  if (Expected<1) or (Expected>LOG_COMPRESSED_MAX_RAW) or
    (Length(PackedData)=0) or (Length(PackedData)>768) then
    raise Exception.Create('Invalid compressed log block size');
  Z:=Default(TZStream);SetLength(Result,Expected+1);
  if inflateInit(Z)<>Z_OK then raise Exception.Create('Log decompression initialization failed');
  try
    Z.next_in:=PByte(PackedData);Z.avail_in:=Length(PackedData);
    Z.next_out:=PByte(Result);Z.avail_out:=Length(Result);
    Status:=inflate(Z,Z_FINISH);
    if (Status<>Z_STREAM_END) or (Z.total_out<>Cardinal(Expected)) or (Z.avail_in<>0) then
      raise Exception.Create('Invalid compressed log block');
    SetLength(Result,Expected);
  finally inflateEnd(Z);end;
end;
end.
