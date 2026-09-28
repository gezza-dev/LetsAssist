unit GuiCaptureMonitorSelection;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, StdCtrls, LetsAssistCaptureIntf, LetsAssistDisplayPreference,
  LetsAssistLog;
type
  TCaptureDisplayEnumerator = function: TCaptureDisplayList of object;
  TCaptureDisplayApplier = procedure(const Display: TCaptureDisplayInfo) of object;
  TCaptureActiveQuery = function: Boolean of object;
  TCaptureMonitorLog = procedure(Level: TLogLevel; const Message: string) of object;
  { Extracted from MainForm's Windows monitor selection. The original combo,
    messages, geometry preference and stale-display fallback are shared. }
  TCaptureMonitorSelection = class
  private
    FCombo:TComboBox;
    FDisplays:TCaptureDisplayList;
    FSelected:TCaptureDisplayInfo;
    FConfigured,FConfiguring:Boolean;
    FEnumerate:TCaptureDisplayEnumerator;
    FApply:TCaptureDisplayApplier;
    FActive:TCaptureActiveQuery;
    FLog:TCaptureMonitorLog;
    FPreferencePath:string;
    procedure Log(Level:TLogLevel;const Message:string);
    procedure RememberChosenDisplay;
    function SelectedIndex:Integer;
  public
    constructor Create(Combo:TComboBox;Enumerate:TCaptureDisplayEnumerator;
      Apply:TCaptureDisplayApplier;Active:TCaptureActiveQuery;Logger:TCaptureMonitorLog;
      const PreferencePath:string);
    procedure PopulateMonitorList;
    procedure SelectRememberedDisplay;
    procedure ConfigureSelectedMonitor;
    procedure SelectionChanged(Sender:TObject);
    procedure UpdateEnabled(Idle:Boolean);
  end;
{ Windows capture and input use the LCL desktop rectangles. Cocoa supplies
  its native enumeration instead: Retina pixels are not LCL logical points. }
function EnumerateLclCaptureDisplays:TCaptureDisplayList;
implementation
uses Forms, Types, LetsAssistSettingsStore;
function EnumerateLclCaptureDisplays:TCaptureDisplayList;
var I:Integer;Bounds:TRect;
begin
  Screen.UpdateMonitors;
  Result:=nil;SetLength(Result,Screen.MonitorCount);
  for I:=0 to High(Result) do begin
    Bounds:=Screen.Monitors[I].BoundsRect;
    Result[I].Region:=CreateCaptureRegion(Bounds.Left,Bounds.Top,Bounds.Width,Bounds.Height);
    Result[I].Primary:=Screen.Monitors[I].Primary;
  end;
end;
function FindDisplay(const Displays:TCaptureDisplayList;const Region:TCaptureRegion):Integer;
var Regions:array of TCaptureRegion;I:Integer;
begin
  SetLength(Regions,Length(Displays));
  for I:=0 to High(Displays) do Regions[I]:=Displays[I].Region;
  Result:=IndexOfRememberedDisplay(Regions,Region);
end;
constructor TCaptureMonitorSelection.Create(Combo:TComboBox;Enumerate:TCaptureDisplayEnumerator;
  Apply:TCaptureDisplayApplier;Active:TCaptureActiveQuery;Logger:TCaptureMonitorLog;const PreferencePath:string);
begin
  inherited Create;FCombo:=Combo;FEnumerate:=Enumerate;FApply:=Apply;FActive:=Active;
  FLog:=Logger;FPreferencePath:=PreferencePath;
end;
procedure TCaptureMonitorSelection.Log(Level:TLogLevel;const Message:string);
begin if Assigned(FLog) then FLog(Level,Message);end;
procedure TCaptureMonitorSelection.PopulateMonitorList;
var I:Integer;Found,Suffix:string;Region:TCaptureRegion;
begin
  FDisplays:=FEnumerate();FCombo.Items.Clear;Found:='';
  for I:=0 to High(FDisplays) do begin
    Region:=FDisplays[I].Region;
    if FDisplays[I].Primary then Suffix:=' (primary)' else Suffix:='';
    FCombo.Items.Add(Format('Monitor %d - %dx%d%s',[I+1,Region.Width,Region.Height,Suffix]));
    if Found<>'' then Found:=Found+', ';
    Found:=Found+Format('%d: %dx%d at %d,%d%s',[I+1,Region.Width,Region.Height,Region.Left,Region.Top,Suffix]);
    if FDisplays[I].Primary then FCombo.ItemIndex:=I;
  end;
  if (FCombo.ItemIndex<0) and (FCombo.Items.Count>0) then FCombo.ItemIndex:=0;
  if Found='' then Log(llWarning,'No display was found to capture')
  else Log(llInfo,Format('Displays found: %d - %s',[Length(FDisplays),Found]));
end;
function TCaptureMonitorSelection.SelectedIndex:Integer;
begin
  Result:=FCombo.ItemIndex;
  if (Result<0) or (Result>=Length(FDisplays)) then
    raise Exception.Create('No capture monitor is available');
end;
procedure TCaptureMonitorSelection.ConfigureSelectedMonitor;
var Attached:TCaptureDisplayList;Chosen:TCaptureRegion;Found:Integer;
begin
  if FActive() then raise Exception.Create('Cannot change monitor while capture is active');
  FConfiguring:=True;
  try
    Chosen:=FDisplays[SelectedIndex].Region;Attached:=FEnumerate();
    Found:=FindDisplay(Attached,Chosen);
    if Found<0 then begin
      if Length(Attached)=0 then raise Exception.Create('No screen is attached to capture');
      Log(llWarning,Format('The chosen screen (%dx%d at %d,%d) is no longer attached; the list has been rebuilt and the primary screen selected',
        [Chosen.Width,Chosen.Height,Chosen.Left,Chosen.Top]));
      PopulateMonitorList;Chosen:=FDisplays[SelectedIndex].Region;
      Attached:=FEnumerate();Found:=FindDisplay(Attached,Chosen);
      if Found<0 then raise Exception.Create('No attached screen could be selected to capture');
    end;
    { Resolve the live native token even when a reattached display has exactly
      the same geometry. Never use a stale CGDirectDisplayID for input. }
    FApply(Attached[Found]);FSelected:=Attached[Found];FConfigured:=True;
  finally FConfiguring:=False;end;
end;
procedure TCaptureMonitorSelection.RememberChosenDisplay;
var Lines:TStringList;
begin
  try
    ForceDirectories(ExtractFileDir(FPreferencePath));Lines:=TStringList.Create;
    try Lines.Add(FormatRememberedDisplay(FSelected.Region));WriteSettings(FPreferencePath,Lines);
    finally Lines.Free;end;
  except on E:Exception do Log(llWarning,'The chosen screen could not be remembered: '+E.Message);end;
end;
procedure TCaptureMonitorSelection.SelectRememberedDisplay;
var Found:Integer;Lines:TStringList;Remembered:TCaptureRegion;
begin
  if not SettingsExist(FPreferencePath) then Exit;
  Lines:=TStringList.Create;
  try
    try ReadSettings(FPreferencePath,Lines);
    except on E:Exception do begin Log(llWarning,'The remembered screen could not be read: '+E.Message);Exit;end;end;
    if (Lines.Count=0) or not ParseRememberedDisplay(Lines[0],Remembered) then begin
      Log(llWarning,'The remembered screen was not in a form this understands; the primary screen is selected');Exit;
    end;
  finally Lines.Free;end;
  Found:=FindDisplay(FDisplays,Remembered);
  if Found<0 then begin
    Log(llInfo,Format('The screen remembered from last time (%dx%d at %d,%d) is not attached; the primary screen is selected',
      [Remembered.Width,Remembered.Height,Remembered.Left,Remembered.Top]));Exit;
  end;
  FCombo.ItemIndex:=Found;
  Log(llInfo,Format('Screen remembered from last time: %dx%d at %d,%d',
    [Remembered.Width,Remembered.Height,Remembered.Left,Remembered.Top]));
end;
procedure TCaptureMonitorSelection.SelectionChanged(Sender:TObject);
var Chosen:TCaptureRegion;
begin
  if FConfiguring or (Length(FDisplays)=0) or FActive() then Exit;
  if (FCombo.ItemIndex<0) or (FCombo.ItemIndex>=Length(FDisplays)) then Exit;
  Chosen:=FDisplays[FCombo.ItemIndex].Region;
  if FConfigured and (Chosen.Left=FSelected.Region.Left) and (Chosen.Top=FSelected.Region.Top) and
    (Chosen.Width=FSelected.Region.Width) and (Chosen.Height=FSelected.Region.Height) then Exit;
  try
    ConfigureSelectedMonitor;
    Log(llInfo,Format('Capture monitor changed to %dx%d at %d,%d',
      [FSelected.Region.Width,FSelected.Region.Height,FSelected.Region.Left,FSelected.Region.Top]));
    RememberChosenDisplay;
  except on E:Exception do Log(llWarning,'The capture monitor could not be changed: '+E.Message);end;
end;
procedure TCaptureMonitorSelection.UpdateEnabled(Idle:Boolean);
begin FCombo.Enabled:=Idle and not FActive();end;
end.
