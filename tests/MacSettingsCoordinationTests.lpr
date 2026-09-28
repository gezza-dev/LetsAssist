program MacSettingsCoordinationTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, LetsAssistSettingsStore;
var L: TStringList; I: Integer; Dir: string;
begin
  if ParamCount<>1 then Halt(2);
  Dir:=IncludeTrailingPathDelimiter(ParamStr(1));
  EnableUnifiedSettings(Dir);
  L:=TStringList.Create;
  try
    for I:=1 to 100 do begin
      L.Clear;L.Add(IntToStr(I));
      WriteSettings(Dir+'theme-v1.txt',L);
    end;
  finally L.Free; end;
end.
