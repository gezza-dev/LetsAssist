unit MacAppearance;
{$mode objfpc}{$H+}
{$modeswitch objectivec1}
interface
procedure SetMacApplicationAppearance(Mode: Integer);
implementation
uses CocoaAll;
type
  TApplicationAppearance = objccategory external(NSApplication)
    procedure setAppearance(value: NSAppearance); message 'setAppearance:';
  end;
procedure SetMacApplicationAppearance(Mode: Integer);
var Appearance: NSAppearance;
begin
  case Mode of
    0: Appearance := NSAppearance.appearanceNamed(NSAppearanceNameAqua);
    1: Appearance := NSAppearance.appearanceNamed(NSSTR('NSAppearanceNameDarkAqua'));
    else Appearance := nil;
  end;
  NSApplication.sharedApplication.setAppearance(Appearance);
end;
end.
