unit LetsAssistLogArchiveIO;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils;
function FlushArchiveFile(Handle:THandle):Boolean;
function CommitArchiveFile(const Source,Dest:string):Boolean;
function NativeArchiveHash(const Path:string;Count:Int64):string;
implementation
{$IFDEF WINDOWS}
uses Windows;
function BCryptOpenAlgorithmProvider(out H: Pointer; Name, Impl: PWideChar;
  Flags: Cardinal): LongInt; stdcall; external 'bcrypt.dll';
function BCryptCloseAlgorithmProvider(H: Pointer; Flags: Cardinal): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptCreateHash(H: Pointer; out Hash: Pointer; Obj: Pointer;
  ObjSize: Cardinal; Secret: Pointer; SecretSize, Flags: Cardinal): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptHashData(H: Pointer; Data: Pointer; Size, Flags: Cardinal): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptFinishHash(H: Pointer; Data: Pointer; Size, Flags: Cardinal): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptDestroyHash(H: Pointer): LongInt; stdcall; external 'bcrypt.dll';

{$ELSE}
uses BaseUnix, Unix;
{$IFDEF DARWIN}
type TSHA256Context=array[0..25] of Cardinal;
function CC_SHA256_Init(var C:TSHA256Context):LongInt;cdecl;external '/usr/lib/libSystem.B.dylib';
function CC_SHA256_Update(var C:TSHA256Context;Data:Pointer;Len:Cardinal):LongInt;cdecl;external '/usr/lib/libSystem.B.dylib';
function CC_SHA256_Final(Digest:Pointer;var C:TSHA256Context):LongInt;cdecl;external '/usr/lib/libSystem.B.dylib';
{$ELSE}
{$IFDEF LINUX}
{ OpenSSL's public SHA256_CTX: h[8], Nl/Nh, data[16], num/md_len. }
type TSHA256Context=array[0..27] of Cardinal;
function CC_SHA256_Init(var C:TSHA256Context):LongInt;cdecl;external 'crypto' name 'SHA256_Init';
function CC_SHA256_Update(var C:TSHA256Context;Data:Pointer;Len:SizeUInt):LongInt;cdecl;external 'crypto' name 'SHA256_Update';
function CC_SHA256_Final(Digest:Pointer;var C:TSHA256Context):LongInt;cdecl;external 'crypto' name 'SHA256_Final';
{$ELSE}{$FATAL Unsupported archive hashing platform}{$ENDIF}
{$ENDIF}
{$ENDIF}
procedure Require(Value:Boolean;const Message:string);
begin if not Value then raise Exception.Create(Message);end;
function Hex(const S:RawByteString):string;
var I:Integer;
begin Result:='';for I:=1 to Length(S) do Result:=Result+IntToHex(Byte(S[I]),2);end;
function FlushArchiveFile(Handle:THandle):Boolean;
begin
 {$IFDEF WINDOWS}Result:=FlushFileBuffers(Handle);{$ELSE}Result:=fpFsync(Handle)=0;{$ENDIF}
end;
function CommitArchiveFile(const Source,Dest:string):Boolean;
{$IFNDEF WINDOWS}var Dir:THandle;{$ENDIF}
begin
 {$IFDEF WINDOWS}
 Result:=MoveFileEx(PChar(Source),PChar(Dest),MOVEFILE_REPLACE_EXISTING or $00000008);
 {$ELSE}
 Result:=fpRename(Source,Dest)=0;
 if not Result then Exit;
 Dir:=fpOpen(ExtractFileDir(Dest),O_RDONLY);
 if Dir<0 then Exit(False);
 try Result:=fpFsync(Dir)=0;finally fpClose(Dir);end;
 {$ENDIF}
end;
{$IFDEF WINDOWS}
function NativeArchiveHash(const Path: string; Count: Int64): string;
var Alg, Hash: Pointer; S: TFileStream; Buffer: array[0..65535] of Byte;
  Digest: RawByteString; N: Integer;
begin
  Require((Count >= 0) and (Count <= Int64(1024) * 1024 * 1024), 'Log snapshot too large');
  Alg := nil; Hash := nil;
  Require(BCryptOpenAlgorithmProvider(Alg, 'SHA256', nil, 0) = 0, 'Cannot open SHA256');
  try
    Require(BCryptCreateHash(Alg, Hash, nil, 0, nil, 0, 0) = 0, 'Cannot create SHA256');
    try
      if Count > 0 then
      begin
        S := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
        try
          Require(S.Size >= Count, 'Log snapshot is shorter than expected');
          while Count > 0 do
          begin
            N := SizeOf(Buffer); if Count < N then N := Count;
            S.ReadBuffer(Buffer, N);
            Require(BCryptHashData(Hash, @Buffer, N, 0) = 0, 'Cannot hash log');
            Dec(Count, N);
          end;
        finally S.Free; end;
      end;
      SetLength(Digest, 32);
      Require(BCryptFinishHash(Hash, @Digest[1], 32, 0) = 0, 'Cannot finish SHA256');
      Result := Hex(Digest);
    finally BCryptDestroyHash(Hash); end;
  finally BCryptCloseAlgorithmProvider(Alg, 0); end;
end;

{$ELSE}
function NativeArchiveHash(const Path:string;Count:Int64):string;
var C:TSHA256Context;S:TFileStream;Buffer:array[0..65535] of Byte;
 Digest:RawByteString;N:Integer;
begin
 Require((Count>=0) and (Count<=Int64(1024)*1024*1024),'Log snapshot too large');
 Require(CC_SHA256_Init(C)=1,'Cannot create SHA256');
 if Count>0 then begin
  S:=TFileStream.Create(Path,fmOpenRead or fmShareDenyNone);
  try
   Require(S.Size>=Count,'Log snapshot is shorter than expected');
   while Count>0 do begin
    N:=SizeOf(Buffer);if Count<N then N:=Count;
    S.ReadBuffer(Buffer,N);
    Require(CC_SHA256_Update(C,@Buffer,N)=1,'Cannot hash log');Dec(Count,N);
   end;
  finally S.Free;end;
 end;
 SetLength(Digest,32);
 Require(CC_SHA256_Final(@Digest[1],C)=1,'Cannot finish SHA256');
 Result:=Hex(Digest);
end;
{$ENDIF}
end.
