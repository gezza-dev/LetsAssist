program ListeningPortTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, LetsAssistListeningPort;

procedure Check(Value: Boolean; const Message: string);
begin if not Value then raise Exception.Create(Message); end;

const Invalid: array[0..10] of string =
  ('', '0', '65536', '-1', '+80', '$50', '1.5', '12 34', 'http', '999999', '80'+#10+'81');
var Port, ActivePort: Word; I: Integer; Dir, Path: string; ID: TGUID;
  Lines: TStringList; Rejected: Boolean;
begin
  for I := Low(Invalid) to High(Invalid) do
    Check(not TryParseListeningPort(Invalid[I], Port), 'Accepted invalid port: '+Invalid[I]);
  Check(TryParseListeningPort('1', Port) and (Port=1), 'Minimum port');
  Check(TryParseListeningPort('65535', Port) and (Port=65535), 'Maximum port');
  Check(TryParseListeningPort(' 45820 ', Port) and (Port=45820), 'Whitespace');
  CreateGUID(ID);
  Dir := GetTempDir + 'LetsAssist-port-' + GUIDToString(ID);
  Path := IncludeTrailingPathDelimiter(Dir)+'listening-port.txt';
  Lines := TStringList.Create;
  try
    Check(LoadListeningPort(Path)=45820, 'Default without a preference');
    SaveListeningPort(Path, 49000);
    ActivePort := LoadListeningPort(Path);
    Check(ActivePort=49000, 'Persisted port was not loaded');
    SaveListeningPort(Path, 49001);
    Check((ActivePort=49000) and (LoadListeningPort(Path)=49001), 'Stored/active separation');
    Rejected := False;
    try SaveListeningPort(Path, 0);
    except on E: EConvertError do Rejected := True; end;
    Check(Rejected and (LoadListeningPort(Path)=49001), 'Invalid save replaced a good setting');
    Lines.Text := '65536'; Lines.SaveToFile(Path);
    Check(LoadListeningPort(Path)=45820, 'Invalid saved port fallback');
    Lines.Text := '49000'+LineEnding+'49001'; Lines.SaveToFile(Path);
    Check(LoadListeningPort(Path)=45820, 'Multiline saved port fallback');
    Lines.Text := StringOfChar('9', 100); Lines.SaveToFile(Path);
    Check(LoadListeningPort(Path)=45820, 'Oversized file fallback');
    WriteLn('PASS listening port: validation, defaults, atomic replacement and restart semantics');
  finally
    Lines.Free; DeleteFile(Path); RemoveDir(Dir);
  end;
end.
