program LinuxDisplayModesTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,SysUtils,Types,fpjson,LinuxDisplayModes,LinuxDesktopCommand,
 LetsAssistDisplayModes,LetsAssistCaptureIntf;
var CurrentMode:string='1';Rotation:Integer=1;Disconnected,Duplicate:Boolean;Changes:Integer;
function Fixture(const Executable:string;const Arguments:array of string):string;
var Root,Output:TJSONObject;Outputs,Modes:TJSONArray;I:Integer;Suffix:string;
begin
 if (Length(Arguments)=1) and (Arguments[0]='-j') then begin
  Root:=TJSONObject.Create;Outputs:=TJSONArray.Create;Root.Add('outputs',Outputs);
  try
   for I:=0 to Ord(Duplicate) do begin
    Output:=TJSONObject.Create(['name','eDP-1','id',I+1,'connected',not Disconnected,'enabled',True,
      'currentModeId',CurrentMode,'rotation',Rotation,'scale',1.25]);Outputs.Add(Output);
    Output.Add('pos',TJSONObject.Create(['x',0,'y',0]));Modes:=TJSONArray.Create;Output.Add('modes',Modes);
    Modes.Add(TJSONObject.Create(['id','1','size',TJSONObject.Create(['width',1920,'height',1200]),'refreshRate',60.0]));
    Modes.Add(TJSONObject.Create(['id','2','size',TJSONObject.Create(['width',1600,'height',900]),'refreshRate',60.0]));
    Modes.Add(TJSONObject.Create(['id','3','size',TJSONObject.Create(['width',1600,'height',900]),'refreshRate',75.0]));
   end;
   Result:=Root.AsJSON;
  finally Root.Free;end;
 end else begin
  if (Length(Arguments)<>1) or (Pos('output.eDP-1.mode.',Arguments[0])<>1) then raise Exception.Create('Unexpected desktop command');
  Suffix:=Copy(Arguments[0],Length('output.eDP-1.mode.')+1,MaxInt);
  if not ((Suffix='1') or (Suffix='2') or (Suffix='3')) then raise Exception.Create('Invalid fixture mode');
  CurrentMode:=Suffix;Inc(Changes);Result:='';
 end;
end;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
var Control:IDisplayModeControl;Region,Physical:TCaptureRegion;Modes:TDisplayModes;Current:Cardinal;
 Failed:Boolean;Before,I,Chosen:Integer;Bounds:TRect;Original:Cardinal;
begin
 try
 Application.Initialize;DesktopCommandFixture:=@Fixture;
 Region:=Default(TCaptureRegion);Region.Width:=1536;Region.Height:=960;
 Control:=CreateLinuxDisplayModeControl(Region);Modes:=Control.Modes(Current);
 Check((Current=1) and (Length(Modes)=2),'Current mode pinning and native duplicate collapse');
 Check((Modes[1].Width=1280) and (Modes[1].Height=720) and (Modes[1].RefreshRate=75),'Fractional logical geometry and preferred refresh');
 Control.Apply(Modes[1].NativeId);Check(CurrentMode='3','Wrong native mode requested');
 Control.Restore;Check(CurrentMode='1','Original mode not restored');
 Control.Apply(Modes[1].NativeId);CurrentMode:='2';Before:=Changes;Control.Restore;
 Check((CurrentMode='2') and (Changes=Before),'Restore overwrote an external user change');
 Control:=nil;CurrentMode:='1';Rotation:=2;Region.Width:=960;Region.Height:=1536;
 Control:=CreateLinuxDisplayModeControl(Region);Physical:=Control.CaptureRegion;
 Check((Physical.Width=1200) and (Physical.Height=1920),'Rotated capture geometry');
 Disconnected:=True;Failed:=False;try Modes:=Control.Modes(Current);except Failed:=True;end;
 Check(Failed,'Disconnected monitor remained addressable');Control:=nil;Disconnected:=False;Rotation:=1;
 Duplicate:=True;Region.Width:=1536;Region.Height:=960;Failed:=False;
 try Control:=CreateLinuxDisplayModeControl(Region);except Failed:=True;end;
 Check(Failed,'Ambiguous portal monitor match accepted');Duplicate:=False;Control:=nil;
 DesktopCommandFixture:=nil;
 if (ParamStr(1)='--live-read-only') or (ParamStr(1)='--live-apply') then begin
  Bounds:=Screen.PrimaryMonitor.BoundsRect;Region.Left:=Bounds.Left;Region.Top:=Bounds.Top;
  Region.Width:=Bounds.Width;Region.Height:=Bounds.Height;
  Control:=CreateLinuxDisplayModeControl(Region);Modes:=Control.Modes(Current);
  Check((Length(Modes)>0) and (Current<>0),'Live read-only KScreen catalog empty');
  WriteLn('PASS read-only native KScreen catalog: modes=',Length(Modes));
  if ParamStr(1)='--live-apply' then begin
   Original:=Current;Chosen:=-1;
   for I:=0 to High(Modes) do
    if (Modes[I].NativeId<>Original) and (Modes[I].Width>=1024) and (Modes[I].Height>=576) and
      (Modes[I].Width<Region.Width) and (Modes[I].Height<=Region.Height) and (Modes[I].RefreshRate<=60.5) then
     if (Chosen<0) or (Modes[I].Width>Modes[Chosen].Width) then Chosen:=I;
   Check(Chosen>=0,'No safe lower-resolution mode is available for this live test');
   try
    Control.Apply(Modes[Chosen].NativeId);Sleep(700);
    Physical:=Control.CaptureRegion;Check((Physical.Width=Modes[Chosen].PixelWidth) and
     (Physical.Height=Modes[Chosen].PixelHeight),'Live physical mode did not apply');
   finally Control.Restore;end;
   Modes:=Control.Modes(Current);Check(Current=Original,'Live original mode did not restore');
   WriteLn('PASS LIVE native display mode: lower resolution, verified physical geometry and exact original-mode restoration');
  end;
  Control:=nil;
 end;
 WriteLn('PASS native display control fixtures: scale/rotation, catalog IDs, atomic apply, restore ownership and hotplug rejection');
 except on E:Exception do begin Control:=nil;WriteLn(StdErr,'FAIL display mode test: ',E.Message);Halt(1);end;end;
end.
