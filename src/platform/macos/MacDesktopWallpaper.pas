unit MacDesktopWallpaper;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistDesktopWallpaper, MacScreenCapture;
type
  TMacDesktopWallpaper=class(TDesktopWallpaperControl)
  private
    FNative:TMacCaptureAccess;
    FHandle:Pointer;
  protected
    function GetHidden:Boolean;override;
  public
    constructor Create(Native:TMacCaptureAccess);
    destructor Destroy;override;
    procedure Hide;override;
    procedure Restore;override;
  end;
implementation
type
  TOpen=function:Pointer;cdecl;
  TAction=function(Handle:Pointer):LongInt;cdecl;
  TClose=procedure(Handle:Pointer);cdecl;
constructor TMacDesktopWallpaper.Create(Native:TMacCaptureAccess);
begin
  inherited Create;FNative:=Native;
  FHandle:=TOpen(FNative.Symbol('la_wallpaper_open'))();
  if FHandle=nil then raise Exception.Create('Wallpaper control unavailable');
end;
destructor TMacDesktopWallpaper.Destroy;
begin
  if FHandle<>nil then TClose(FNative.Symbol('la_wallpaper_close'))(FHandle);
  inherited Destroy;
end;
function TMacDesktopWallpaper.GetHidden:Boolean;
begin Result:=TAction(FNative.Symbol('la_wallpaper_hidden'))(FHandle)<>0;end;
procedure TMacDesktopWallpaper.Hide;
begin
  if TAction(FNative.Symbol('la_wallpaper_hide'))(FHandle)<>0 then
    raise Exception.Create('macOS did not apply the wallpaper state');
end;
procedure TMacDesktopWallpaper.Restore;
begin
  if TAction(FNative.Symbol('la_wallpaper_restore'))(FHandle)<>0 then
    raise Exception.Create('macOS did not restore the wallpaper state');
end;
end.
