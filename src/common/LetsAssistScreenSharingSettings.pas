unit LetsAssistScreenSharingSettings;
{$mode objfpc}{$H+}
interface
function LoadGrayscaleFontSmoothing(const Directory: string): Boolean;
procedure SaveGrayscaleFontSmoothing(const Directory: string; Enabled: Boolean);
implementation
uses Classes, SysUtils, LetsAssistSettingsStore;
function LoadGrayscaleFontSmoothing(const Directory: string): Boolean;
var L:TStringList; P:string;
begin
  Result:=True; P:=IncludeTrailingPathDelimiter(Directory)+'screen-sharing-v1.txt';
  if not SettingsExist(P) then Exit;
  L:=TStringList.Create;
  try
    ReadSettings(P,L);
    if (L.Count<>1) or not TryStrToBool(L[0],Result) then
      raise EConvertError.Create('Invalid screen sharing preference');
  finally L.Free; end;
end;
procedure SaveGrayscaleFontSmoothing(const Directory: string; Enabled: Boolean);
var L:TStringList;
begin
  L:=TStringList.Create;
  try L.Add(BoolToStr(Enabled,True));
    WriteSettings(IncludeTrailingPathDelimiter(Directory)+'screen-sharing-v1.txt',L);
  finally L.Free; end;
end;
end.
