program LogArchiveIOTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils,Classes,LetsAssistLogArchive,LetsAssistLogArchiveIO;
procedure Check(B:Boolean;const Detail:string);
begin if not B then raise Exception.Create(Detail);end;
var Root,Path,Dest:string;G:TGUID;S:TFileStream;Raw:RawByteString;Failed:Boolean;
begin
 try
  CreateGUID(G);Root:=IncludeTrailingPathDelimiter(GetTempDir)+'LetsAssistHash-'+GUIDToString(G);
  ForceDirectories(Root);Path:=Root+'/source';Dest:=Root+'/dest';
  Raw:='abc';S:=TFileStream.Create(Path,fmCreate);
  try S.WriteBuffer(Raw[1],Length(Raw));Check(FlushArchiveFile(S.Handle),'File flush failed');finally S.Free;end;
  Check(ArchiveHash(Path,0)='E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855','Empty SHA256 differs from standard');
  Check(ArchiveHash(Path,3)='BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD','abc SHA256 differs from standard');
  Failed:=False;try ArchiveHash(Path,4);except Failed:=True;end;Check(Failed,'Short snapshot accepted');
  Failed:=False;try ArchiveHash(Path,-1);except Failed:=True;end;Check(Failed,'Negative snapshot accepted');
  Check(CommitArchiveFile(Path,Dest),'Atomic initial commit failed');
  Check(FileExists(Dest) and not FileExists(Path),'Commit left source or lost target');
  S:=TFileStream.Create(Path,fmCreate);S.Free;
  Check(CommitArchiveFile(Path,Dest) and (ArchiveFileSize(Dest)=0),'Atomic replacement failed');
  Check(not CommitArchiveFile(Path,Dest),'Missing staged source accepted');
  DeleteFile(Dest);RemoveDir(Root);
  WriteLn('PASS archive I/O: standard SHA256 vectors, snapshot bounds, flush, atomic rename/replace and missing source');
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
