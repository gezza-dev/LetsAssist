unit LinuxDisplayModes;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses LetsAssistDisplayModes,LetsAssistCaptureIntf;
function CreateLinuxDisplayModeControl(const LogicalRegion:TCaptureRegion):IDisplayModeControl;
function LinuxDisplayLogicalRegion(const Control:IDisplayModeControl):TCaptureRegion;
function LinuxDisplayModesAvailable:Boolean;
implementation
uses Classes,SysUtils,Math,fpjson,jsonparser,Forms,LinuxDesktopCommand,LinuxDesktopEnvironment;
type
  ILinuxDisplayGeometry=interface
    ['{D7D04622-794A-47C8-88A4-F88FA3D90767}']
    function LogicalRegion:TCaptureRegion;
  end;
  TLinuxDisplayModeControl=class(TInterfacedObject,IDisplayModeControl,IDisplayLayoutControl,ILinuxDisplayGeometry)
  private
    FName,FOriginal,FLastApplied:string;FOutputID:Integer;
    FKeys:TStringList;
    function ReadOutput:TJSONObject;
    function Key(const ID:string):Cardinal;
    procedure SetMode(const ID:string);
  public
    constructor Create(const Region:TCaptureRegion);
    destructor Destroy;override;
    function Modes(out Current:Cardinal):TDisplayModes;
    procedure Apply(NativeId:Cardinal);
    procedure Restore;
    function CaptureRegion:TCaptureRegion;
    function LogicalRegion:TCaptureRegion;
    function DesktopLayout:TDesktopLayout;
  end;
function ReadConfig:TJSONObject;
var Data:TJSONData;
begin
  if LinuxIsGnome then Data:=GetJSON(RunDesktopCommand('/usr/bin/python3',[LinuxGnomeHelper,'display-read']))
  else Data:=GetJSON(RunDesktopCommand('/usr/bin/kscreen-doctor',['-j']));
  if not (Data is TJSONObject) then begin Data.Free;raise Exception.Create('Invalid KScreen configuration');end;
  Result:=TJSONObject(Data);
end;
function ActiveOutput(Output:TJSONObject):Boolean;
begin Result:=Output.Get('connected',False) and Output.Get('enabled',False);end;
function ModeSize(Output:TJSONObject;const ID:string;Logical:Boolean):TCaptureRegion;
var Modes:TJSONArray;Mode,Size,Position:TJSONObject;I,W,H,T,Rotation:Integer;Scale:Double;
begin
  Result:=Default(TCaptureRegion);Modes:=Output.Arrays['modes'];
  for I:=0 to Modes.Count-1 do begin
    Mode:=Modes.Objects[I];if Mode.Get('id','')<>ID then Continue;
    Size:=Mode.Objects['size'];W:=Size.Get('width',0);H:=Size.Get('height',0);
    Rotation:=Output.Get('rotation',1);
    if not (Rotation in [1,2,4,8]) then raise Exception.Create('Unsupported KScreen rotation');
    if Rotation in [2,8] then begin T:=W;W:=H;H:=T;end;
    if Logical then begin
      Scale:=Output.Get('scale',1.0);
      if IsNan(Scale) or IsInfinite(Scale) or (Scale<0.25) or (Scale>8) then raise Exception.Create('Invalid KScreen scale');
      W:=Round(W/Scale);H:=Round(H/Scale);
    end;
    if (W<1) or (W>32768) or (H<1) or (H>32768) then raise Exception.Create('Invalid KScreen dimensions');
    Position:=Output.Objects['pos'];Result.Left:=Position.Get('x',0);Result.Top:=Position.Get('y',0);
    Result.Width:=W;Result.Height:=H;Exit;
  end;
  raise Exception.Create('The selected KScreen mode is no longer available');
end;
function SameRegion(const A,B:TCaptureRegion):Boolean;
begin Result:=(A.Left=B.Left) and (A.Top=B.Top) and (A.Width=B.Width) and (A.Height=B.Height);end;
function SafeKey(const Key:string):Boolean;
var C:Char;
begin
  Result:=False;if (Key='') or (Length(Key)>128) then Exit;
  for C in Key do if not (C in ['a'..'z','A'..'Z','0'..'9','-','_']) then Exit;
  Result:=True;
end;
constructor TLinuxDisplayModeControl.Create(const Region:TCaptureRegion);
var Config:TJSONObject;Outputs:TJSONArray;Output:TJSONObject;I,Matches:Integer;Current:string;
begin
  inherited Create;FKeys:=TStringList.Create;
  if not LinuxIsKDE and not LinuxIsGnome then
    raise Exception.Create('Native resolution control requires KDE or GNOME');
  Config:=ReadConfig;Matches:=0;
  try
    Outputs:=Config.Arrays['outputs'];
    for I:=0 to Outputs.Count-1 do begin
      Output:=Outputs.Objects[I];if not ActiveOutput(Output) then Continue;
      Current:=Output.Get('currentModeId','');
      if SameRegion(ModeSize(Output,Current,True),Region) then begin
        Inc(Matches);FName:=Output.Get('name','');FOutputID:=Output.Get('id',-1);
      end;
    end;
  finally Config.Free;end;
  if (Matches<>1) or not SafeKey(FName) or (FOutputID<0) then
    raise Exception.Create('The portal monitor could not be uniquely matched to KScreen');
end;
destructor TLinuxDisplayModeControl.Destroy;
begin try Restore;except end;FKeys.Free;inherited Destroy;end;
function TLinuxDisplayModeControl.ReadOutput:TJSONObject;
var Config,Output:TJSONObject;Outputs:TJSONArray;I:Integer;
begin
  Result:=nil;Config:=ReadConfig;
  try
    Outputs:=Config.Arrays['outputs'];
    for I:=0 to Outputs.Count-1 do begin
      Output:=Outputs.Objects[I];
      if (Output.Get('name','')=FName) and (Output.Get('id',-1)=FOutputID) and ActiveOutput(Output) then begin
        Result:=TJSONObject(Output.Clone);Break;
      end;
    end;
  finally Config.Free;end;
  if Result=nil then raise Exception.Create('The selected display is no longer active');
end;
function TLinuxDisplayModeControl.Key(const ID:string):Cardinal;
var I:Integer;
begin
  if not SafeKey(ID) then raise Exception.Create('Unsupported KScreen mode identifier');
  I:=FKeys.IndexOf(ID);
  if I<0 then begin
    if FKeys.Count>=4096 then raise Exception.Create('KScreen mode catalog changed too many times');
    I:=FKeys.Add(ID);
  end;
  Result:=I+1;
end;
function TLinuxDisplayModeControl.Modes(out Current:Cardinal):TDisplayModes;
var Output,Mode:TJSONObject;Catalog:TJSONArray;ID:string;Region,Physical:TCaptureRegion;D:TDisplayMode;I:Integer;
  procedure Add(Mode:TJSONObject);
  begin
    ID:=Mode.Get('id','');Region:=ModeSize(Output,ID,True);Physical:=ModeSize(Output,ID,False);
    D:=Default(TDisplayMode);D.NativeId:=Key(ID);D.Width:=Region.Width;D.Height:=Region.Height;
    D.PixelWidth:=Physical.Width;D.PixelHeight:=Physical.Height;D.RefreshRate:=Mode.Get('refreshRate',0.0);
    if IsNan(D.RefreshRate) or IsInfinite(D.RefreshRate) or (D.RefreshRate<0) then Exit;
    AddDisplayMode(Result,D,Current);
  end;
begin
  Result:=nil;Output:=ReadOutput;
  try
    ID:=Output.Get('currentModeId','');Current:=Key(ID);Catalog:=Output.Arrays['modes'];
    for I:=0 to Catalog.Count-1 do if Catalog.Objects[I].Get('id','')=ID then begin Add(Catalog.Objects[I]);Break;end;
    for I:=0 to Catalog.Count-1 do Add(Catalog.Objects[I]);
  finally Output.Free;end;
end;
procedure TLinuxDisplayModeControl.SetMode(const ID:string);
var Output:TJSONObject;Deadline:QWord;
begin
  if not SafeKey(ID) then raise Exception.Create('Invalid KScreen mode identifier');
  Output:=ReadOutput;try ModeSize(Output,ID,True);finally Output.Free;end;
  if LinuxIsGnome then RunDesktopCommand('/usr/bin/python3',[LinuxGnomeHelper,'display-set',FName,ID])
  else RunDesktopCommand('/usr/bin/kscreen-doctor',['output.'+FName+'.mode.'+ID]);
  Deadline:=GetTickCount64+2000;
  repeat
    Output:=ReadOutput;
    try if Output.Get('currentModeId','')=ID then Exit;finally Output.Free;end;
    Sleep(20);
  until GetTickCount64>=Deadline;
  raise Exception.Create('KScreen did not confirm the selected display mode');
end;
procedure TLinuxDisplayModeControl.Apply(NativeId:Cardinal);
var Output:TJSONObject;Original,Chosen:string;
begin
  if (NativeId<1) or (NativeId>Cardinal(FKeys.Count)) then raise Exception.Create('Unknown display mode');
  Chosen:=FKeys[NativeId-1];Output:=ReadOutput;
  try Original:=Output.Get('currentModeId','');ModeSize(Output,Chosen,True);finally Output.Free;end;
  if Chosen=Original then Exit;
  if FOriginal='' then FOriginal:=Original;FLastApplied:=Chosen;
  SetMode(Chosen);
end;
procedure TLinuxDisplayModeControl.Restore;
var Output:TJSONObject;Current:string;
begin
  if FOriginal='' then Exit;
  Output:=ReadOutput;try Current:=Output.Get('currentModeId','');finally Output.Free;end;
  { Preserve changes made by the assisted user outside this session. }
  if Current=FLastApplied then SetMode(FOriginal);
  FOriginal:='';FLastApplied:='';
end;
function TLinuxDisplayModeControl.CaptureRegion:TCaptureRegion;
var Output:TJSONObject;
begin Output:=ReadOutput;try Result:=ModeSize(Output,Output.Get('currentModeId',''),False);finally Output.Free;end;end;
function TLinuxDisplayModeControl.LogicalRegion:TCaptureRegion;
var Output:TJSONObject;
begin Output:=ReadOutput;try Result:=ModeSize(Output,Output.Get('currentModeId',''),True);finally Output.Free;end;end;
function TLinuxDisplayModeControl.DesktopLayout:TDesktopLayout;
var Region:TCaptureRegion;I,Inset:Integer;
begin
  Region:=LogicalRegion;Result:=Default(TDesktopLayout);Result.Height:=Region.Height;
  for I:=0 to Screen.MonitorCount-1 do if (Screen.Monitors[I].Left=Region.Left) and (Screen.Monitors[I].Top=Region.Top) then begin
    Inset:=Screen.Monitors[I].WorkareaRect.Top-Region.Top;
    Result.TopInset:=EnsureRange(Inset,0,Integer(Region.Height div 4));Break;
  end;
end;
function LinuxDisplayModesAvailable:Boolean;
var Config:TJSONObject;Outputs:TJSONArray;I:Integer;
begin
  Result:=False;if not LinuxIsKDE and not LinuxIsGnome then Exit;
  try
    Config:=ReadConfig;
    try
      Outputs:=Config.Arrays['outputs'];
      for I:=0 to Outputs.Count-1 do if ActiveOutput(Outputs.Objects[I]) then Exit(True);
    finally Config.Free;end;
  except Result:=False;end;
end;
function CreateLinuxDisplayModeControl(const LogicalRegion:TCaptureRegion):IDisplayModeControl;
begin Result:=TLinuxDisplayModeControl.Create(LogicalRegion);end;
function LinuxDisplayLogicalRegion(const Control:IDisplayModeControl):TCaptureRegion;
var Geometry:ILinuxDisplayGeometry;
begin
  if not Supports(Control,ILinuxDisplayGeometry,Geometry) then raise Exception.Create('Linux display geometry is unavailable');
  Result:=Geometry.LogicalRegion;
end;
end.
