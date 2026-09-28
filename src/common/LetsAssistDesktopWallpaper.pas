unit LetsAssistDesktopWallpaper;
{$mode objfpc}{$H+}
interface
type
  { Native, UI-thread-only session override. Restore must preserve the user's
    original desktop. Implementations also restore/release on destruction. }
  TDesktopWallpaperControl = class abstract
  protected
    function GetHidden:Boolean;virtual;abstract;
  public
    procedure Hide;virtual;abstract;
    procedure Restore;virtual;abstract;
    property Hidden:Boolean read GetHidden;
  end;
implementation
end.
