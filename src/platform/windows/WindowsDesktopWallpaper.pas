unit WindowsDesktopWallpaper;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, Windows, LetsAssistDesktopWallpaper;
type
  IWallpaperBackend = interface
    ['{17268A42-70EF-45B9-9C36-DC9B94256E7A}']
    function Enabled: Boolean;
    procedure SetEnabled(Value: Boolean);
  end;
  { UI-thread only. Journal is written before changing the user's desktop. }
  TDesktopWallpaperGuard = class(TDesktopWallpaperControl)
  private
    FBackend: IWallpaperBackend;
    FPath: string;
    FRestore, FHidden: Boolean;
    FMutex: THandle;
    procedure Journal(Value: Boolean);
  protected
    function GetHidden:Boolean;override;
  public
    constructor Create(const Directory: string; const Backend: IWallpaperBackend = nil);
    destructor Destroy; override;
    procedure Hide;override;
    procedure Restore;override;
  end;
function CreateSystemWallpaperBackend: IWallpaperBackend;
implementation
uses ActiveX, ComObj, LetsAssistSettingsStore;
type
  IDesktopWallpaper = interface(IUnknown)
    ['{B92B56A9-8B55-4E14-9A89-0199BBB6F93B}']
    function SetWallpaper(Monitor, FileName: PWideChar): HRESULT; stdcall;
    function GetWallpaper(Monitor: PWideChar; out FileName: PWideChar): HRESULT; stdcall;
    function GetMonitorDevicePathAt(Index: UINT; out ID: PWideChar): HRESULT; stdcall;
    function GetMonitorDevicePathCount(out Count: UINT): HRESULT; stdcall;
    function GetMonitorRECT(ID: PWideChar; out R: TRect): HRESULT; stdcall;
    function SetBackgroundColor(Color: DWORD): HRESULT; stdcall;
    function GetBackgroundColor(out Color: DWORD): HRESULT; stdcall;
    function SetPosition(Position: DWORD): HRESULT; stdcall;
    function GetPosition(out Position: DWORD): HRESULT; stdcall;
    function SetSlideshow(Items: IUnknown): HRESULT; stdcall;
    function GetSlideshow(out Items: IUnknown): HRESULT; stdcall;
    function SetSlideshowOptions(Options, Tick: DWORD): HRESULT; stdcall;
    function GetSlideshowOptions(out Options, Tick: DWORD): HRESULT; stdcall;
    function AdvanceSlideshow(Monitor: PWideChar; Direction: DWORD): HRESULT; stdcall;
    function GetStatus(out State: DWORD): HRESULT; stdcall;
    function Enable(Value: BOOL): HRESULT; stdcall;
  end;
  TWindowsWallpaperBackend = class(TInterfacedObject, IWallpaperBackend)
    function Enabled: Boolean;
    procedure SetEnabled(Value: Boolean);
  end;
function CreateSystemWallpaperBackend: IWallpaperBackend;
begin Result := TWindowsWallpaperBackend.Create; end;
const WallpaperClass: TGUID = '{C2CF3110-460E-4FC1-B9D0-8A1C0C9CC4BD}';
function Wallpaper: IDesktopWallpaper;
begin Result := CreateComObject(WallpaperClass) as IDesktopWallpaper; end;
function TWindowsWallpaperBackend.Enabled: Boolean;
var S: DWORD; Init: HRESULT; W: IDesktopWallpaper;
begin
  Init := CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
  try W := Wallpaper; OleCheck(W.GetStatus(S)); Result := (S and 1) <> 0;
  finally W := nil; if Init >= 0 then CoUninitialize; end;
end;
procedure TWindowsWallpaperBackend.SetEnabled(Value: Boolean);
var Init: HRESULT; W: IDesktopWallpaper; S: DWORD;
begin
  Init := CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
  try
    W := Wallpaper; OleCheck(W.Enable(Value));
    OleCheck(W.GetStatus(S));
    if ((S and 1) <> 0) <> Value then raise Exception.Create('Windows did not apply the wallpaper state');
  finally W := nil; if Init >= 0 then CoUninitialize; end;
end;
function TDesktopWallpaperGuard.GetHidden:Boolean;
begin Result:=FHidden;end;
procedure TDesktopWallpaperGuard.Journal(Value: Boolean);
var S: TStringList;
begin
  S := TStringList.Create;
  try S.Add(BoolToStr(Value, True)); WriteSettings(FPath, S); finally S.Free; end;
end;
constructor TDesktopWallpaperGuard.Create(const Directory: string; const Backend: IWallpaperBackend);
var S: TStringList; R: DWORD;
begin
  inherited Create;
  FPath := IncludeTrailingPathDelimiter(Directory) + 'wallpaper-recovery.txt';
  FBackend := Backend;
  if not Assigned(FBackend) then
  begin
    FMutex := CreateMutexW(nil, False, 'Local\LetsAssist.DesktopWallpaper');
    if FMutex = 0 then RaiseLastOSError;
    R := WaitForSingleObject(FMutex, 0);
    if not (R in [WAIT_OBJECT_0, WAIT_ABANDONED]) then
    begin CloseHandle(FMutex); FMutex := 0; raise Exception.Create('Wallpaper control is already in use'); end;
    FBackend := CreateSystemWallpaperBackend;
  end;
  S := TStringList.Create;
  try
    if SettingsExist(FPath) then ReadSettings(FPath, S);
    FRestore := (S.Count > 0) and SameText(S[0], 'True');
    if FRestore then Restore;
  finally S.Free; end;
end;
procedure TDesktopWallpaperGuard.Hide;
begin
  if FHidden then Exit;
  if FRestore then Restore;
  if FBackend.Enabled then
  begin
    Journal(True);
    FRestore := True;
    FBackend.SetEnabled(False);
  end;
  FHidden := True;
end;
procedure TDesktopWallpaperGuard.Restore;
begin
  if FRestore then
  begin
    FBackend.SetEnabled(True);
    Journal(False);
    FRestore := False;
  end;
  FHidden := False;
end;
destructor TDesktopWallpaperGuard.Destroy;
begin
  try if Assigned(FBackend) then Restore; except { Keep journal for next startup. } end;
  FBackend := nil;
  if FMutex <> 0 then begin ReleaseMutex(FMutex); CloseHandle(FMutex); end;
  inherited Destroy;
end;
end.
