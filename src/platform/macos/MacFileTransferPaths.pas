unit MacFileTransferPaths;
{$mode objfpc}{$H+}
interface
function MacTransferPathAllowed(const Path: string): Boolean;
implementation
uses SysUtils, BaseUnix, Unix;
const MNT_LOCAL = $1000; // Darwin sys/mount.h
function MacTransferPathAllowed(const Path: string): Boolean;
var I, Start: Integer; Part, Prefix: string; Info: Stat; FS: TStatFS;
begin
  Result:=False;
  if (Path='') or (Path[1]<>'/') or (Length(Path)>1400) then Exit;
  for I:=1 to Length(Path) do if Ord(Path[I])<32 then Exit;
  { Match Windows' local-files-only policy and reparse-point rejection.
    Existing components must be regular files/directories, never symlinks,
    device nodes, sockets or FIFOs. A missing final leaf is allowed for save. }
  Prefix:='/'; Start:=2;
  if (fpStatFS(PChar(Prefix),@FS)<>0) or ((FS.fflags and MNT_LOCAL)=0) then Exit;
  for I:=2 to Length(Path)+1 do
    if (I>Length(Path)) or (Path[I]='/') then begin
      Part:=Copy(Path,Start,I-Start); Start:=I+1;
      if (Part='.') or (Part='..') then Exit;
      if Part='' then Continue;
      if Prefix<>'/' then Prefix:=Prefix+'/';
      Prefix:=Prefix+Part;
      if fpLstat(PChar(Prefix),Info)<>0 then begin
        if (fpGetErrno=ESysENOENT) and (I>Length(Path)) then Exit(True);
        Exit;
      end;
      if not fpS_ISDIR(Info.st_mode) and not fpS_ISREG(Info.st_mode) then Exit;
      if (I<=Length(Path)) and not fpS_ISDIR(Info.st_mode) then Exit;
      if (fpStatFS(PChar(Prefix),@FS)<>0) or ((FS.fflags and MNT_LOCAL)=0) then Exit;
    end;
  Result:=True;
end;
end.
