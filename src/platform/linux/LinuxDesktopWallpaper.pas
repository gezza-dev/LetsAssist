unit LinuxDesktopWallpaper;
{$mode objfpc}{$H+}
interface
uses SysUtils,fpjson,LetsAssistDesktopWallpaper,LetsAssistCaptureIntf;
type
  TWallpaperCaptureRegion=function:TCaptureRegion of object;
  { Only the selected Plasma containment is modified. A private journal is
    committed first; restore changes only settings still owned by this guard. }
  TLinuxDesktopWallpaper=class(TDesktopWallpaperControl)
  private
    FDirectory,FJournal,FAsset:string;
    FSnapshot:TJSONObject;
    FLock:LongInt;
    FRegion:TWallpaperCaptureRegion;
    procedure Journal;
    procedure ValidateSnapshot;
    function Evaluate(const Kind,Script:string;Payload:TJSONObject):TJSONObject;
  protected function GetHidden:Boolean;override;
  public
    constructor Create(const Directory:string;Region:TWallpaperCaptureRegion);
    destructor Destroy;override;
    procedure Hide;override;
    procedure Restore;override;
  end;
implementation
uses Classes,BaseUnix,Unix,Linux,LetsAssistLinuxFileFlags,Graphics,Types,URIParser,jsonparser,
 LetsAssistSettingsStore,LinuxDesktopCommand,LinuxDesktopEnvironment;
function WallpaperFlock(FD,Operation:LongInt):LongInt;cdecl;external 'c' name 'flock';
const
  ScriptPrelude=
    'function group(d){var c=ConfigFile("plasma-org.kde.plasma.desktop-appletsrc","Containments");'+
    'return ConfigFile(ConfigFile(ConfigFile(ConfigFile(c,String(d.id)),"Wallpaper"),"org.kde.image"),"General");}'+
    'function desktop(p){var ds=desktopsForActivity(p.activity);for(var i=0;i<ds.length;i++)'+
    'if(ds[i].id===p.desktopId)return ds[i];return null;}';
  SnapshotScript=
    'var ds=desktopsForActivity(currentActivity()), found=[];for(var i=0;i<ds.length;i++){'+
    'var r=screenGeometry(ds[i].screen);if(Math.round(r.x)===p.left&&Math.round(r.y)===p.top&&'+
    'Math.round(r.width)===p.width&&Math.round(r.height)===p.height)found.push(ds[i]);}'+
    'if(found.length!==1)throw new Error("The selected desktop is ambiguous");'+
    'var d=found[0],g=group(d),keys=g.keyList;'+
    'print(JSON.stringify({version:1,activity:currentActivity(),desktopId:d.id,plugin:d.wallpaperPlugin,'+
    'hadImage:keys.indexOf("Image")>=0,image:String(g.readEntry("Image")||""),'+
    'hadFill:keys.indexOf("FillMode")>=0,fill:String(g.readEntry("FillMode")||"")}));';
  HideScript=
    'var d=desktop(p);if(!d||d.wallpaperPlugin!==p.plugin)throw new Error("Desktop changed before wallpaper override");'+
    'var g=group(d),keys=g.keyList;'+
    'if((keys.indexOf("Image")>=0)!==p.hadImage||String(g.readEntry("Image")||"")!==p.image||'+
    '(keys.indexOf("FillMode")>=0)!==p.hadFill||String(g.readEntry("FillMode")||"")!==p.fill)'+
    'throw new Error("Wallpaper settings changed before override");'+
    'd.wallpaperPlugin="org.kde.image";d.currentConfigGroup=["Wallpaper","org.kde.image","General"];'+
    'd.writeConfig("Image",p.assetURI);d.writeConfig("FillMode",2);d.reloadConfig();'+
    'print(JSON.stringify({status:"hidden"}));';
  RestoreScript=
    'var d=desktop(p);if(!d){print(JSON.stringify({status:"removed"}));}else{'+
    'var g=group(d),owns=String(g.readEntry("Image")||"")===p.assetURI;'+
    'if(owns){var active=d.wallpaperPlugin==="org.kde.image";'+
    'if(active)d.wallpaperPlugin=p.plugin==="org.kde.image"?"org.kde.color":p.plugin;'+
    'if(p.hadImage)g.writeEntry("Image",p.image);else g.deleteEntry("Image");'+
    'if(String(g.readEntry("FillMode"))==="2"){if(p.hadFill)g.writeEntry("FillMode",p.fill);else g.deleteEntry("FillMode");}'+
    'if(active)d.wallpaperPlugin=p.plugin;d.reloadConfig();}'+
    'print(JSON.stringify({status:owns?"restored":"preserved"}));}';
function TLinuxDesktopWallpaper.Evaluate(const Kind,Script:string;Payload:TJSONObject):TJSONObject;
var Data:TJSONData;Code:string;
begin
  Code:='// LetsAssist wallpaper '+Kind+LineEnding+ScriptPrelude+'var p='+Payload.AsJSON+';'+Script;
  if LinuxIsGnome then begin
    Data:=GetJSON(RunDesktopCommand('/usr/bin/python3',[LinuxGnomeHelper,'wallpaper',Kind,Payload.AsJSON]));
    if not (Data is TJSONObject) then begin Data.Free;raise Exception.Create('Invalid GNOME wallpaper response');end;
    Exit(TJSONObject(Data));
  end;
  try Data:=GetJSON(Trim(RunDesktopCommand('/usr/bin/qdbus6',[
    'org.kde.plasmashell','/PlasmaShell','org.kde.PlasmaShell.evaluateScript',Code])));
  except on E:Exception do raise Exception.Create('Plasma wallpaper '+Kind+': '+E.Message);end;
  if not (Data is TJSONObject) then begin Data.Free;raise Exception.Create('Invalid Plasma wallpaper response');end;
  Result:=TJSONObject(Data);
end;
procedure TLinuxDesktopWallpaper.ValidateSnapshot;
var Leaf,Plugin,Activity:string;C:Char;I:Integer;
begin
  if FSnapshot.Get('version',0)<>1 then raise Exception.Create('Invalid wallpaper recovery version');
  if (FSnapshot.Get('desktopId',Int64(-1))<0) or (FSnapshot.Get('desktopId',Int64(-1))>High(Cardinal)) then
    raise Exception.Create('Invalid wallpaper recovery desktop');
  Plugin:=FSnapshot.Get('plugin','');if (Plugin='') or (Length(Plugin)>256) then raise Exception.Create('Invalid wallpaper recovery plugin');
  for C in Plugin do if not (C in ['a'..'z','A'..'Z','0'..'9','-','_','.']) then raise Exception.Create('Invalid wallpaper recovery plugin');
  Activity:=FSnapshot.Get('activity','');if Length(Activity)>128 then raise Exception.Create('Invalid wallpaper recovery activity');
  Leaf:=FSnapshot.Get('assetLeaf','');
  if (Length(Leaf)<>Length('wallpaper-session-')+32+4) or (Copy(Leaf,1,Length('wallpaper-session-'))<>'wallpaper-session-') or
    (Copy(Leaf,Length(Leaf)-3,4)<>'.png') then raise Exception.Create('Invalid wallpaper recovery image');
  for I:=Length('wallpaper-session-')+1 to Length(Leaf)-4 do if not (Leaf[I] in ['0'..'9','a'..'f','A'..'F']) then
    raise Exception.Create('Invalid wallpaper recovery image');
  FAsset:=FDirectory+Leaf;FSnapshot.Strings['assetURI']:=FilenameToURI(FAsset);
end;
procedure TLinuxDesktopWallpaper.Journal;
var Lines:TStringList;
begin
  Lines:=TStringList.Create;
  try if FSnapshot<>nil then Lines.Add(FSnapshot.AsJSON);WriteSettings(FJournal,Lines);finally Lines.Free;end;
end;
constructor TLinuxDesktopWallpaper.Create(const Directory:string;Region:TWallpaperCaptureRegion);
var Runtime,LockPath,Raw:string;Info:Stat;Lines:TStringList;Data:TJSONData;Reply:TJSONObject;Payload:TJSONObject;
begin
  inherited Create;FLock:=-1;FRegion:=Region;FDirectory:=IncludeTrailingPathDelimiter(ExpandFileName(Directory));
  if not LinuxIsKDE and not LinuxIsGnome then raise Exception.Create('Wallpaper control requires KDE or GNOME');
  Payload:=TJSONObject.Create;
  try Reply:=Evaluate('probe','print(JSON.stringify({available:typeof ConfigFile==="function"&&typeof desktopsForActivity==="function"}));',Payload);
    try if not Reply.Get('available',False) then raise Exception.Create('Plasma wallpaper control is unavailable');finally Reply.Free;end;
  finally Payload.Free;end;
  Runtime:=GetEnvironmentVariable('XDG_RUNTIME_DIR');
  if (Runtime='') or (Runtime[1]<>'/') or (fpLStat(PChar(Runtime),Info)<>0) or not FPS_ISDIR(Info.st_mode) or
    (Info.st_uid<>fpGetEUid) or ((Info.st_mode and &77)<>0) then raise Exception.Create('Private desktop runtime directory is unavailable');
  LockPath:=IncludeTrailingPathDelimiter(Runtime)+'letsassist-wallpaper.lock';
  FLock:=fpOpen(PChar(LockPath),O_RDWR or O_CREAT or LINUX_OPEN_NOFOLLOW or O_CLOEXEC,&600);
  if (FLock<0) or (fpFStat(FLock,Info)<>0) or not FPS_ISREG(Info.st_mode) or (Info.st_uid<>fpGetEUid) or
    (Info.st_nlink<>1) or ((Info.st_mode and &77)<>0) then raise Exception.Create('Unsafe wallpaper guard lock');
  if WallpaperFlock(FLock,2 or 4)<>0 then raise Exception.Create('Wallpaper control is already in use');
  if LinuxIsGnome then FJournal:=FDirectory+'gnome-wallpaper-recovery-v1.txt'
  else FJournal:=FDirectory+'linux-wallpaper-recovery-v1.txt';Lines:=TStringList.Create;
  try
    if SettingsExist(FJournal) then ReadSettings(FJournal,Lines);
    if Lines.Count>1 then raise Exception.Create('Invalid wallpaper recovery journal');
    if Lines.Count=1 then begin
      Raw:=Lines[0];Data:=GetJSON(Raw);
      if not (Data is TJSONObject) then begin Data.Free;raise Exception.Create('Invalid wallpaper recovery journal');end;
      FSnapshot:=TJSONObject(Data);ValidateSnapshot;Restore;
    end;
  finally Lines.Free;end;
end;
destructor TLinuxDesktopWallpaper.Destroy;
begin
  try Restore;except end;
  FSnapshot.Free;
  if FLock>=0 then begin WallpaperFlock(FLock,8);fpClose(FLock);end;
  inherited Destroy;
end;
function TLinuxDesktopWallpaper.GetHidden:Boolean;
begin Result:=FSnapshot<>nil;end;
procedure TLinuxDesktopWallpaper.Hide;
var Region:TCaptureRegion;Payload,Reply:TJSONObject;G:TGUID;Leaf:string;
  Bitmap:TBitmap;PNG:TPortableNetworkGraphic;FD:LongInt;Stream:THandleStream;
begin
  if Hidden then Exit;
  if not Assigned(FRegion) then raise Exception.Create('The captured desktop is unavailable');
  Region:=FRegion();Payload:=TJSONObject.Create(['left',Region.Left,'top',Region.Top,'width',Region.Width,'height',Region.Height]);
  try FSnapshot:=Evaluate('snapshot',SnapshotScript,Payload);finally Payload.Free;end;
  CreateGUID(G);Leaf:=GUIDToString(G);Leaf:=StringReplace(StringReplace(StringReplace(Leaf,'{','',[rfReplaceAll]),'}','',[rfReplaceAll]),'-','',[rfReplaceAll]);
  FSnapshot.Add('assetLeaf','wallpaper-session-'+Leaf+'.png');ValidateSnapshot;
  try
    FD:=fpOpen(PChar(FAsset),O_WRONLY or O_CREAT or O_EXCL or LINUX_OPEN_NOFOLLOW or O_CLOEXEC,&600);
    if FD<0 then raise Exception.Create('Cannot create the session wallpaper image');
    Stream:=THandleStream.Create(FD);Bitmap:=TBitmap.Create;PNG:=TPortableNetworkGraphic.Create;
    try
      Bitmap.SetSize(1,1);Bitmap.PixelFormat:=pf24bit;Bitmap.Canvas.Brush.Color:=clBlack;Bitmap.Canvas.FillRect(Rect(0,0,1,1));
      PNG.Assign(Bitmap);PNG.SaveToStream(Stream);
      if fpFsync(FD)<>0 then raise Exception.Create('Cannot flush the session wallpaper image');
    finally PNG.Free;Bitmap.Free;Stream.Free;fpClose(FD);end;
    Journal; { The recovery state is durable before Plasma changes. }
    Reply:=Evaluate('hide',HideScript,FSnapshot);
    try if Reply.Get('status','')<>'hidden' then raise Exception.Create('Plasma did not hide the wallpaper');finally Reply.Free;end;
  except
    try Restore;except end;
    raise;
  end;
end;
procedure TLinuxDesktopWallpaper.Restore;
var Reply:TJSONObject;Status:string;Saved:TJSONObject;Asset:string;
begin
  if FSnapshot=nil then Exit;
  ValidateSnapshot;Reply:=Evaluate('restore',RestoreScript,FSnapshot);
  try
    Status:=Reply.Get('status','');
    if (Status<>'restored') and (Status<>'preserved') and (Status<>'removed') then
      raise Exception.Create('Plasma did not restore the session wallpaper');
  finally Reply.Free;end;
  Saved:=FSnapshot;Asset:=FAsset;FSnapshot:=nil;
  try Journal;except FSnapshot:=Saved;raise;end;
  Saved.Free;DeleteFile(Asset);FAsset:='';
end;
end.
