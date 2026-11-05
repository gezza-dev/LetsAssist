unit LinuxApplicationIcon;
{$mode objfpc}{$H+}
interface
procedure InitializeLinuxApplicationIcon;
implementation
uses Forms,SysUtils,qt5;
procedure InitializeLinuxApplicationIcon;
var Path:WideString;Icon:QIconH;
begin
  Path:=UTF8Decode(ExtractFilePath(ParamStr(0))+'LetsAssist.ico');
  if not FileExists(UTF8Encode(Path)) then raise Exception.Create('LetsAssist application icon is missing');
  Application.Icon.LoadFromFile(UTF8Encode(Path));
  Icon:=QIcon_Create(@Path);
  try
    if QIcon_isNull(Icon) then raise Exception.Create('Cannot load the LetsAssist application icon');
    QApplication_setWindowIcon(Icon);
  finally QIcon_Destroy(Icon);end;
end;
end.
