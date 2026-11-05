unit LinuxFileTransferPaths;
{$mode objfpc}{$H+}
interface
function LinuxTransferPathAllowed(const Path:string):Boolean;
function LinuxTransferHandleAllowed(Handle:LongInt):Boolean;
implementation
uses SysUtils,BaseUnix,Unix;
function LocalFilesystem(const FS:TStatFS):Boolean;
begin
  { Linux has no Darwin MNT_LOCAL flag. Allow known local filesystems;
    unknown/network/FUSE/pseudo filesystems are not advertised for transfer.
    Values are the public Linux magic.h ABI. }
  case LongWord(FS.fstype) of
    $EF53,$9123683E,$58465342,$2FC12FC1,$4D44,$2011BAB0,$5346544E,
    $01021994,$858458F6,$794C7630,$9660,$15013346,$F15F,$73717368:
      Result:=True;
  else Result:=False;end;
end;
function LinuxTransferHandleAllowed(Handle:LongInt):Boolean;
var Info:Stat;FS:TStatFS;
begin
  Result:=(fpFStat(Handle,Info)=0) and FPS_ISREG(Info.st_mode) and
    (fpFStatFS(Handle,@FS)=0) and LocalFilesystem(FS);
end;
function LinuxTransferPathAllowed(const Path:string):Boolean;
var I,Start:Integer;Part,Prefix:string;Info:Stat;FS:TStatFS;
begin
  Result:=False;if (Path='') or (Path[1]<>'/') or (Length(Path)>1400) then Exit;
  for I:=1 to Length(Path) do if Ord(Path[I])<32 then Exit;
  Prefix:='/';Start:=2;
  if (fpStatFS(PChar(Prefix),@FS)<>0) or not LocalFilesystem(FS) then Exit;
  for I:=2 to Length(Path)+1 do
    if (I>Length(Path)) or (Path[I]='/') then begin
      Part:=Copy(Path,Start,I-Start);Start:=I+1;
      if (Part='.') or (Part='..') then Exit;
      if Part='' then Continue;
      if Prefix<>'/' then Prefix:=Prefix+'/';Prefix:=Prefix+Part;
      if fpLStat(PChar(Prefix),Info)<>0 then begin
        if (fpGetErrno=ESysENOENT) and (I>Length(Path)) then Exit(True);
        Exit;
      end;
      if not FPS_ISREG(Info.st_mode) and not FPS_ISDIR(Info.st_mode) then Exit;
      if (I<=Length(Path)) and not FPS_ISDIR(Info.st_mode) then Exit;
      if (fpStatFS(PChar(Prefix),@FS)<>0) or not LocalFilesystem(FS) then Exit;
    end;
  Result:=True;
end;
end.
