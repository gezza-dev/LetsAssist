program LinuxSettingsStoreTests;
{$mode objfpc}{$H+}
uses cthreads, Classes, SysUtils, BaseUnix, fpjson, jsonparser,
  LetsAssistSettingsStore, LetsAssistLogPaths;
type TWriter=class(TThread)
  Directory,FileName,Failure:string;
  procedure Execute;override;
end;
procedure Check(B:Boolean;const Why:string);
begin if not B then raise Exception.Create(Why);end;
procedure TWriter.Execute;
var L:TStringList;I:Integer;
begin
  L:=TStringList.Create;
  try
    for I:=1 to 20 do begin
      L.Clear;L.Add(IntToStr(I));WriteSettings(Directory+FileName,L);
    end;
  except on E:Exception do Failure:=E.Message;end;
  L.Free;
end;
procedure ExpectRejected(const Dir,Why:string);
var Rejected:Boolean;
begin
  Rejected:=False;
  try EnableUnifiedSettings(Dir);except on E:Exception do Rejected:=True;end;
  Check(Rejected,Why);
end;
var Dir,Outside,AliasPath,Raw:string;ID:TGUID;A,B:TWriter;L:TStringList;
  Info:Stat;D:TJSONData;
begin
  CreateGUID(ID);Dir:=IncludeTrailingPathDelimiter(GetTempDir)+'letsassist-linux-settings-'+GUIDToString(ID)+'/';
  Outside:=ExcludeTrailingPathDelimiter(Dir)+'-outside';AliasPath:=ExcludeTrailingPathDelimiter(Dir)+'-alias';
  try
    EnableUnifiedSettings(Dir);
    Check((fpStat(ExcludeTrailingPathDelimiter(Dir),Info)=0) and ((Info.st_mode and &777)=&700),'Directory privacy');
    Check((fpStat(Dir+'settings.json',Info)=0) and ((Info.st_mode and &777)=&600),'File privacy');
    A:=TWriter.Create(True);B:=TWriter.Create(True);
    try
      A.Directory:=Dir;A.FileName:='theme-v1.txt';B.Directory:=Dir;B.FileName:='listening-port.txt';
      A.Start;B.Start;A.WaitFor;B.WaitFor;
      Check((A.Failure='') and (B.Failure=''),'Concurrent settings writes failed');
      L:=TStringList.Create;
      try
        ReadSettings(Dir+'theme-v1.txt',L);Check((L.Count=1) and (L[0]='20'),'Lost theme update');
        ReadSettings(Dir+'listening-port.txt',L);Check((L.Count=1) and (L[0]='20'),'Lost port update');
        L.LoadFromFile(Dir+'settings.json');Raw:=L.Text;D:=GetJSON(Raw);
        try Check(D.FindPath('schemaVersion').AsInteger=1,'Changed shared settings schema');finally D.Free;end;
      finally L.Free;end;
    finally A.Free;B.Free;end;
    Check(fpSymlink(PChar(ExcludeTrailingPathDelimiter(Dir)),PChar(AliasPath))=0,'Create directory symlink fixture');
    ExpectRejected(AliasPath,'Followed directory symlink');
    Check(fpLink(PChar(Dir+'settings.json'),PChar(Outside))=0,'Create hardlink fixture');
    ExpectRejected(Dir,'Accepted settings with extra hardlink');DeleteFile(Outside);
    DeleteFile(Dir+'settings.json');
    Check(fpSymlink(PChar(Outside),PChar(Dir+'settings.json'))=0,'Create file symlink fixture');
    ExpectRejected(Dir,'Followed settings symlink');Check(not FileExists(Outside),'Wrote outside settings directory');
    WriteLn('PASS: private atomic shared settings, concurrent updates and unsafe path rejection');
  finally
    fpUnlink(PChar(AliasPath));fpUnlink(PChar(Dir+'settings.json'));
    DeleteFile(Dir+'.settings.lock');DeleteFile(Outside);RemoveDir(Dir);
  end;
end.
