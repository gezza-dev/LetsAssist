program LinuxThemeTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,SysUtils,Graphics,qt5,LetsAssistTheme,LinuxDesktopCommand;
var Scheme:string;Palette:QPaletteH;Color:QColorH;
function Fixture(const Executable:string;const Arguments:array of string):string;
begin
 if (Executable<>'/usr/bin/gsettings') or (Length(Arguments)<>3) or
 (Arguments[0]<>'get') or (Arguments[1]<>'org.gnome.desktop.interface') or
 (Arguments[2]<>'color-scheme') then raise Exception.Create('Unexpected theme query');
 if Scheme='error' then raise Exception.Create('Unavailable settings');
 Result:=Scheme;
end;
procedure CheckWindowPalette;
begin
 Palette:=QPalette_Create();
 try
  QApplication_palette(Palette,QWidgetH(nil));Color:=QColor_Create(QPalette_color(Palette,QPaletteWindow));
  if (QColor_red(Color)<>(ColorToRGB(THEME_WINDOW) and 255)) or
    (QColor_green(Color)<>((ColorToRGB(THEME_WINDOW) shr 8) and 255)) or
    (QColor_blue(Color)<>((ColorToRGB(THEME_WINDOW) shr 16) and 255)) then
    raise Exception.Create('Window decoration palette differs from application theme');
 finally QColor_Destroy(Color);QPalette_Destroy(Palette);end;
end;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
begin
 Application.Initialize;DesktopCommandFixture:=@Fixture;
 Scheme:='''prefer-dark''';SetApplicationTheme(2);Check(not ApplicationThemeIsLight,'GNOME dark preference ignored');CheckWindowPalette;
 Scheme:='''prefer-light''';SetApplicationTheme(2);Check(ApplicationThemeIsLight,'GNOME light change ignored');CheckWindowPalette;
 Scheme:='''default''';SetApplicationTheme(2);Check(ApplicationThemeIsLight,'GNOME default is not light');
 Scheme:='error';SetApplicationTheme(2);
 SetApplicationTheme(1);Check(not ApplicationThemeIsLight,'Explicit dark changed');
 SetApplicationTheme(0);Check(ApplicationThemeIsLight,'Explicit light changed');
 WriteLn('PASS GNOME system theme detection, live preference refresh, unavailable-settings fallback and explicit overrides');
end.
