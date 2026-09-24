program MacRecentTargetsSettingsTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, fpjson, jsonparser, LetsAssistRecentTargets,
  LetsAssistSettingsStore;
procedure Check(Condition:Boolean;const Detail:string);
begin if not Condition then raise Exception.Create(Detail);end;
var Dir,Path:string;ID:TGUID;I:Integer;Items,Loaded:TStringList;
  D:TJSONData;Stream:TFileStream;
begin
  Items:=TStringList.Create;Loaded:=TStringList.Create;
  try
    CreateGUID(ID);
    Dir:=IncludeTrailingPathDelimiter(GetTempDir)+'LetsAssistRecent-'+GUIDToString(ID)+DirectorySeparator;
    ForceDirectories(Dir);
    Path:=Dir+'recent-targets.txt';
    EnableUnifiedSettings(Dir);
    for I:=1 to 12 do RememberTarget(Items,'host-'+IntToStr(I)+'.invalid');
    Check((Items.Count=10) and (Items[0]='host-12.invalid') and
      (Items[9]='host-3.invalid'),'Ten most recent targets');
    RememberTarget(Items,'HOST-7.INVALID');
    Check((Items.Count=10) and (Items[0]='HOST-7.INVALID') and
      (Items[9]='host-3.invalid'),'Repeated target must move to the top');
    RememberTarget(Items,'123 456 789 012');
    Check(Items[0]='123456789012','ID grouping normalized');
    SaveRecentTargets(Path,Items);
    Check(not FileExists(Path),'Recent destinations must be in settings.json');
    Stream:=TFileStream.Create(Dir+'settings.json',fmOpenRead or fmShareDenyNone);
    try D:=GetJSON(Stream);finally Stream.Free;end;
    try
      Check(D is TJSONObject,'Settings JSON object');
      Check(TJSONObject(D).Find('recentTargets') is TJSONArray,'Recent targets JSON array');
      Check((D.FindPath('recentTargets').Count=10) and
        (D.FindPath('recentTargets').Items[0].AsString='123456789012'),
        'Recent target order in JSON');
    finally D.Free;end;
    LoadRecentTargets(Path,Loaded);
    Check(Loaded.Equals(Items),'Restart did not restore chronological order');
    EnableUnifiedSettings(Dir);
    LoadRecentTargets(Path,Loaded);
    Check(Loaded.Equals(Items),'Second startup changed recent targets');
    WriteLn('PASS: ten recent IDs/addresses, duplicate promotion and JSON restart');
  finally
    Loaded.Free;Items.Free;
    if Dir<>'' then begin
      SysUtils.DeleteFile(Dir+'settings.json');
      RemoveDir(Dir);
    end;
  end;
end.
