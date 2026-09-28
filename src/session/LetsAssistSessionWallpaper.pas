unit LetsAssistSessionWallpaper;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistLog, LetsAssistDesktopWallpaper;
type
  TSendWallpaperCommand = function(const Message:UTF8String):Boolean of object;
  TWallpaperCommandLog = procedure(Level:TLogLevel;const Message:string) of object;
  { Assistant-side policy extracted from MainForm Windows. The receiver's
    desktop guard and recovery journal remain in the platform backend. }
  TSessionWallpaperRequest = class
  private
    FHidden,FPending:Boolean;
    FRequestedAt:QWord;
    FSend:TSendWallpaperCommand;
    FLog:TWallpaperCommandLog;
  public
    constructor Create(Send:TSendWallpaperCommand;Logger:TWallpaperCommandLog);
    procedure Reset;
    function Available(Negotiated,CanControl:Boolean):Boolean;
    function Request(Negotiated,CanControl:Boolean;NowTick:QWord):Boolean;
    { True requests the existing remote-error warning dialog. }
    function Receive(Negotiated:Boolean;const Message:UTF8String):Boolean;
    procedure Poll(NowTick:QWord);
    property Hidden:Boolean read FHidden;
    property Pending:Boolean read FPending;
  end;
  { Receiver policy extracted from MainForm Windows. Owns the native guard. }
  TSessionWallpaperReceiver = class
  private
    FControl:TDesktopWallpaperControl;
    FRestoreRetry:QWord;
    FLog:TWallpaperCommandLog;
  public
    constructor Create(Control:TDesktopWallpaperControl;Logger:TWallpaperCommandLog);
    destructor Destroy;override;
    procedure Receive(Negotiated,CanControl:Boolean;const Message:UTF8String;
      Send:TSendWallpaperCommand);
    procedure Restore(NowTick:QWord);
  end;
implementation
constructor TSessionWallpaperReceiver.Create(Control:TDesktopWallpaperControl;Logger:TWallpaperCommandLog);
begin inherited Create;FControl:=Control;FLog:=Logger;end;
destructor TSessionWallpaperReceiver.Destroy;
begin FControl.Free;inherited Destroy;end;
procedure TSessionWallpaperReceiver.Receive(Negotiated,CanControl:Boolean;
  const Message:UTF8String;Send:TSendWallpaperCommand);
var Reply:UTF8String;
begin
  if not Negotiated or not CanControl then Exit;
  if (Message<>'hide') and (Message<>'show') then Exit;
  Reply:='error';
  try
    if not Assigned(FControl) then raise Exception.Create('Wallpaper control unavailable');
    if Message='hide' then FControl.Hide else FControl.Restore;
    if FControl.Hidden then Reply:='hidden' else Reply:='visible';
    if Assigned(FLog) then FLog(llInfo,'Desktop wallpaper session override: '+Reply);
  except on E:Exception do
    if Assigned(FLog) then FLog(llWarning,'Wallpaper change failed: '+E.Message);end;
  if Assigned(Send) then Send(Reply);
end;
procedure TSessionWallpaperReceiver.Restore(NowTick:QWord);
var WasHidden:Boolean;
begin
  if not Assigned(FControl) or (NowTick<FRestoreRetry) then Exit;
  WasHidden:=FControl.Hidden;
  try
    FControl.Restore;FRestoreRetry:=0;
    if WasHidden and Assigned(FLog) then FLog(llInfo,'Desktop wallpaper session override restored');
  except on E:Exception do begin
    FRestoreRetry:=NowTick+10000;
    if Assigned(FLog) then FLog(llWarning,'Wallpaper restore deferred: '+E.Message);
  end;end;
end;
constructor TSessionWallpaperRequest.Create(Send:TSendWallpaperCommand;Logger:TWallpaperCommandLog);
begin inherited Create;FSend:=Send;FLog:=Logger;end;
procedure TSessionWallpaperRequest.Reset;
begin FHidden:=False;FPending:=False;FRequestedAt:=0;end;
function TSessionWallpaperRequest.Available(Negotiated,CanControl:Boolean):Boolean;
begin Result:=Negotiated and CanControl and not FPending;end;
function TSessionWallpaperRequest.Request(Negotiated,CanControl:Boolean;NowTick:QWord):Boolean;
var Command:UTF8String;
begin
  Result:=False;
  if not Available(Negotiated,CanControl) or not Assigned(FSend) then Exit;
  if FHidden then Command:='show' else Command:='hide';
  if not FSend(Command) then Exit;
  FRequestedAt:=NowTick;FPending:=True;Result:=True;
end;
function TSessionWallpaperRequest.Receive(Negotiated:Boolean;const Message:UTF8String):Boolean;
begin
  Result:=False;
  if not Negotiated then Exit;
  if (Message<>'hidden') and (Message<>'visible') and (Message<>'error') then Exit;
  FPending:=False;
  if Message='hidden' then FHidden:=True
  else if Message='visible' then FHidden:=False
  else Result:=True;
end;
procedure TSessionWallpaperRequest.Poll(NowTick:QWord);
begin
  if FPending and ((NowTick<FRequestedAt) or (NowTick-FRequestedAt>10000)) then begin
    FPending:=False;
    if Assigned(FLog) then FLog(llWarning,'Wallpaper command confirmation timed out');
  end;
end;
end.
