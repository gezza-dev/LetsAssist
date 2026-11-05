program LinuxWallpaperTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,Classes,SysUtils,BaseUnix,fpjson,jsonparser,
 LinuxDesktopWallpaper,LinuxDesktopCommand,LetsAssistSettingsStore,LetsAssistCaptureIntf;
type TRegion=class
 function Get:TCaptureRegion;
end;
function TRegion.Get:TCaptureRegion;
begin Result.Left:=0;Result.Top:=0;Result.Width:=Screen.PrimaryMonitor.Width;Result.Height:=Screen.PrimaryMonitor.Height;
 if ParamStr(2)='--live' then WriteLn(StdErr,'LIVE target geometry ',Result.Width,'x',Result.Height);end;
var Directory:string;Owned,ExternalChange,FailRestore,FailHide:Boolean;Changes,Restores:Integer;
function Fixture(const Executable:string;const Arguments:array of string):string;
var Code:string;Lines:TStringList;
begin
 if (Executable<>'/usr/bin/qdbus6') or (Length(Arguments)<>4) then raise Exception.Create('Unexpected wallpaper command');
 Code:=Arguments[3];
 if Pos('// LetsAssist wallpaper probe',Code)=1 then Exit('{"available":true}');
 if Pos('// LetsAssist wallpaper snapshot',Code)=1 then
  Exit('{"version":1,"activity":"fixture-activity","desktopId":2,"plugin":"org.kde.image","hadImage":false,"image":"","hadFill":false,"fill":""}');
 if Pos('// LetsAssist wallpaper hide',Code)=1 then begin
  Lines:=TStringList.Create;
  try ReadSettings(Directory+'linux-wallpaper-recovery-v1.txt',Lines);
   if (Lines.Count<>1) or (Pos('assetLeaf',Lines[0])=0) then raise Exception.Create('Desktop changed before recovery journal commit');
  finally Lines.Free;end;
  Owned:=True;Inc(Changes);if FailHide then raise Exception.Create('Fixture partial desktop mutation');
  Exit('{"status":"hidden"}');
 end;
 if Pos('// LetsAssist wallpaper restore',Code)=1 then begin
  Inc(Restores);if FailRestore then raise Exception.Create('Fixture desktop unavailable');
  Owned:=False;if ExternalChange then Exit('{"status":"preserved"}') else Exit('{"status":"restored"}');
 end;
 raise Exception.Create('Unexpected wallpaper script');
end;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
function LiveState:TJSONObject;
var Data:TJSONData;
begin
 Data:=GetJSON(Trim(RunDesktopCommand('/usr/bin/qdbus6',[
 'org.kde.plasmashell','/PlasmaShell','org.kde.PlasmaShell.evaluateScript',
 'var ds=desktopsForActivity(currentActivity()),a=[];for(var i=0;i<ds.length;i++){var d=ds[i];'+
 'var c=ConfigFile("plasma-org.kde.plasma.desktop-appletsrc","Containments");'+
 'var g=ConfigFile(ConfigFile(ConfigFile(ConfigFile(c,String(d.id)),"Wallpaper"),"org.kde.image"),"General");'+
 'a.push({id:d.id,plugin:d.wallpaperPlugin,keys:Array.prototype.slice.call(g.keyList).sort(),image:String(g.readEntry("Image")||""),fill:String(g.readEntry("FillMode")||"")});}'+
 'print(JSON.stringify({desktops:a}));'])));
 if not (Data is TJSONObject) then begin Data.Free;raise Exception.Create('Invalid live wallpaper state');end;
 Result:=TJSONObject(Data);
end;
var Guard,Other:TLinuxDesktopWallpaper;Provider:TRegion;Failed:Boolean;Lines:TStringList;
 Root:string;Info:Stat;Search:TSearchRec;Before,After:TJSONObject;
begin
 try
 Application.Initialize;Directory:=IncludeTrailingPathDelimiter(ParamStr(1));Check(Directory<>'/','Expected private test directory');
 EnableUnifiedSettings(Directory);Provider:=TRegion.Create;Guard:=nil;Other:=nil;
 try
  if ParamStr(2)='--live' then begin
   DesktopCommandFixture:=nil;
   WriteLn(StdErr,'LIVE wallpaper snapshot');Before:=LiveState;
   WriteLn(StdErr,'LIVE wallpaper create');Guard:=TLinuxDesktopWallpaper.Create(Directory,@Provider.Get);
   WriteLn(StdErr,'LIVE wallpaper hide');Guard.Hide;
   After:=LiveState;
   try Check(After.AsJSON<>Before.AsJSON,'Live wallpaper settings were not changed');finally After.Free;end;
   Check(Guard.Hidden,'Live wallpaper hide not acknowledged');Sleep(500);Guard.Restore;
   After:=LiveState;
   try Check(After.AsJSON=Before.AsJSON,'Live wallpaper settings did not restore exactly');finally After.Free;Before.Free;end;
   Check(not Guard.Hidden,'Live wallpaper restore not acknowledged');Guard.Free;Guard:=nil;
   WriteLn('PASS LIVE selected Plasma desktop: temporary opaque wallpaper, conditional restoration and cleanup');
  end else begin
   DesktopCommandFixture:=@Fixture;
   Guard:=TLinuxDesktopWallpaper.Create(Directory,@Provider.Get);Check(not Guard.Hidden,'Wallpaper constructor changed desktop');
   Failed:=False;try Other:=TLinuxDesktopWallpaper.Create(Directory,@Provider.Get);except Failed:=True;end;
   Check(Failed,'Concurrent wallpaper guard accepted');
   Guard.Hide;Check(Guard.Hidden and Owned and (Changes=1),'Wallpaper override did not apply');
   Check(FindFirst(Directory+'wallpaper-session-*.png',faAnyFile,Search)=0,'Private wallpaper asset missing');
   try Check((fpLStat(PChar(Directory+Search.Name),Info)=0) and ((Info.st_mode and &77)=0),'Wallpaper image permissions');finally FindClose(Search);end;
   Guard.Restore;Check(not Guard.Hidden and not Owned,'Wallpaper restoration did not finish');
   Guard.Hide;ExternalChange:=True;Guard.Restore;Check(not Guard.Hidden and ExternalChange,'Newer user wallpaper state overwritten');ExternalChange:=False;
   FailHide:=True;Failed:=False;try Guard.Hide;except Failed:=True;end;
   Check(Failed and not Guard.Hidden and not Owned,'Partial wallpaper apply did not roll back');FailHide:=False;
   Guard.Hide;FailRestore:=True;Guard.Free;Guard:=nil;
   FailRestore:=False;Guard:=TLinuxDesktopWallpaper.Create(Directory,@Provider.Get);
   Check(not Guard.Hidden and not Owned,'Interrupted-session journal was not recovered');Guard.Free;Guard:=nil;
   Lines:=TStringList.Create;try ReadSettings(Directory+'linux-wallpaper-recovery-v1.txt',Lines);Check(Lines.Count=0,'Recovered wallpaper journal retained state');finally Lines.Free;end;
   WriteLn('PASS wallpaper recovery fixtures: exclusive guard, durable journal before mutation, private assets, rollback, newer-user-state preservation and interrupted-session recovery');
  end;
 finally Guard.Free;Other.Free;Provider.Free;DesktopCommandFixture:=nil;end;
 except on E:Exception do begin WriteLn(StdErr,'FAIL wallpaper test: ',E.Message);Halt(1);end;end;
end.
