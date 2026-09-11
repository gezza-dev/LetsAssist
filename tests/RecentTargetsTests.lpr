program RecentTargetsTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, LetsAssistRecentTargets;
procedure Check(Value: Boolean; const Message: string);
begin if not Value then raise Exception.Create(Message); end;
var Items, Reloaded: TStringList; I: Integer; Dir, Path: string; ID: TGUID;
begin
  Items := TStringList.Create; Reloaded := TStringList.Create;
  CreateGUID(ID); Dir := GetTempDir + 'LetsAssist-history-' + GUIDToString(ID);
  Path := IncludeTrailingPathDelimiter(Dir) + 'recent-targets.txt';
  try
    for I := 1 to 12 do RememberTarget(Items, 'pc-' + IntToStr(I));
    Check((Items.Count=10) and (Items[0]='pc-12') and (Items[9]='pc-3'), 'MRU limit/order');
    RememberTarget(Items, ' PC-5 ');
    Check((Items.Count=10) and (Items[0]='PC-5'), 'Case-insensitive deduplication');
    RememberTarget(Items, '123 456 789'); RememberTarget(Items, '123456789');
    Check((Items[0]='123456789') and (Items[1]='PC-5'), 'Formatted ID deduplication');
    RememberTarget(Items, '[2001:db8::1]:45820');
    RememberTarget(Items, ''); RememberTarget(Items, 'bad'+#10+'line');
    Check(Items[0]='[2001:db8::1]:45820', 'IPv6 and invalid input');
    SaveRecentTargets(Path, Items); LoadRecentTargets(Path, Reloaded);
    Check(Items.Text=Reloaded.Text, 'Persistent round trip');
    RememberTarget(Items, '192.168.1.50:45820');
    SaveRecentTargets(Path, Items); LoadRecentTargets(Path, Reloaded);
    Check(Items.Text=Reloaded.Text, 'Replacing existing history');
    Reloaded.Add('bad'+#9+'entry'); Reloaded.SaveToFile(Path);
    LoadRecentTargets(Path, Items);
    Check((Items.Count=10) and (Items[0]='192.168.1.50:45820'), 'Malformed persisted entry');
    WriteLn('PASS recent targets: limit, order, deduplication, ID/IPv6, persistence and malformed entries');
  finally
    DeleteFile(Path); RemoveDir(Dir); Reloaded.Free; Items.Free;
  end;
end.
