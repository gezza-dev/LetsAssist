unit CaptureMonitorSelectionChecks;
{$mode objfpc}{$H+}
interface
procedure RunCaptureMonitorSelectionChecks(const Directory:string);
implementation
uses Classes,SysUtils,Forms,StdCtrls,Controls,Types,LetsAssistCaptureIntf,
  LetsAssistDisplayPreference,GuiCaptureMonitorSelection,LetsAssistLog,LetsAssistSettingsStore;
type
  TDisplays=class
    Attached:TCaptureDisplayList;
    Applied:TCaptureDisplayInfo;
    ApplyCount:Integer;
    Active,FailApply:Boolean;
    Logs:string;
    function Enumerate:TCaptureDisplayList;
    function Capturing:Boolean;
    procedure Apply(const Display:TCaptureDisplayInfo);
    procedure Log(Level:TLogLevel;const Message:string);
  end;
procedure Check(Value:Boolean;const Message:string);
begin if not Value then raise Exception.Create(Message);end;
function TDisplays.Enumerate:TCaptureDisplayList;
begin Result:=Copy(Attached);end;
function TDisplays.Capturing:Boolean;
begin Result:=Active;end;
procedure TDisplays.Apply(const Display:TCaptureDisplayInfo);
begin
  if FailApply then raise Exception.Create('fixture failure');
  Inc(ApplyCount);Applied:=Display;
end;
procedure TDisplays.Log(Level:TLogLevel;const Message:string);
begin Logs:=Logs+Message+LineEnding;end;
function Display(ID:QWord;Primary:Boolean;X,Y:Integer;W,H:Cardinal):TCaptureDisplayInfo;
begin Result.NativeId:=ID;Result.Primary:=Primary;Result.Region:=CreateCaptureRegion(X,Y,W,H);end;
procedure RunCaptureMonitorSelectionChecks(const Directory:string);
var F:TForm;Combo:TComboBox;Native:TDisplays;Picker:TCaptureMonitorSelection;
    Path:string;Before:Integer;Saved:TStringList;Old:TCaptureDisplayInfo;Bounds:TRect;
  procedure NewPicker;
  begin
    Combo.OnChange:=nil;FreeAndNil(Picker);
    Picker:=TCaptureMonitorSelection.Create(Combo,@Native.Enumerate,@Native.Apply,@Native.Capturing,@Native.Log,Path);
    Picker.PopulateMonitorList;Picker.SelectRememberedDisplay;Picker.ConfigureSelectedMonitor;
    Combo.OnChange:=@Picker.SelectionChanged;
  end;
  function ReadPreference:string;
  begin ReadSettings(Path,Saved);if Saved.Count=0 then Exit('');Result:=Saved[0];end;
  procedure Store(const Value:string);
  begin Saved.Clear;Saved.Add(Value);WriteSettings(Path,Saved);end;
begin
  ForceDirectories(Directory);EnableUnifiedSettings(Directory);Path:=IncludeTrailingPathDelimiter(Directory)+'display-v1.txt';
  F:=TForm.Create(nil);Native:=TDisplays.Create;Saved:=TStringList.Create;Picker:=nil;
  try
    Combo:=TComboBox.Create(F);Combo.Parent:=F;Combo.SetBounds(10,15,300,30);Bounds:=Combo.BoundsRect;
    SetLength(Native.Attached,2);
    Native.Attached[0]:=Display(11,False,-1200,-300,1200,1920);
    Native.Attached[1]:=Display(22,True,0,0,5120,2880);
    NewPicker;
    Check((Combo.ItemIndex=1) and (Native.Applied.NativeId=22),'Native primary need not be first');
    Check(Combo.Items[0]='Monitor 1 - 1200x1920','Original portrait label');
    Check(Combo.Items[1]='Monitor 2 - 5120x2880 (primary)','High resolution fixture, original primary suffix');
    Check(not SettingsExist(Path),'Startup must not write a display preference');
    Check(EqualRect(Bounds,Combo.BoundsRect),'Controller changed original control dimensions');
    Combo.ItemIndex:=0;Picker.SelectionChanged(Combo);
    Check((Native.Applied.NativeId=11) and (ReadPreference='display 1200x1920 at -1200,-300'),'Chosen screen applied and remembered');
    Check(FileExists(IncludeTrailingPathDelimiter(Directory)+'settings.json'),'Preference in settings.json');
    Before:=Native.ApplyCount;Picker.SelectionChanged(Combo);
    Check(Native.ApplyCount=Before,'Theme/refocus must not apply unchanged selection');
    Native.Active:=True;Picker.UpdateEnabled(True);Check(not Combo.Enabled,'Capture locks selection');
    Combo.ItemIndex:=1;Picker.SelectionChanged(Combo);Check(Native.ApplyCount=Before,'Captured selection changed');
    try Picker.ConfigureSelectedMonitor;raise Exception.Create('Active capture was reconfigured');
    except on E:Exception do Check(E.Message='Cannot change monitor while capture is active','Wrong active capture guard');end;
    Native.Active:=False;Picker.UpdateEnabled(False);Check(not Combo.Enabled,'Negotiation/session locks selection');
    Picker.UpdateEnabled(True);Check(Combo.Enabled,'Listening allows selection');
    Old:=Native.Attached[0];Native.Attached[0]:=Native.Attached[1];Native.Attached[1]:=Old;
    NewPicker;Check((Combo.ItemIndex=1) and (Native.Applied.NativeId=11),'Restore by geometry after order change');
    Native.Attached[1].NativeId:=33;Picker.ConfigureSelectedMonitor;
    Check(Native.Applied.NativeId=33,'Refresh native ID for identical reattached geometry');
    SetLength(Native.Attached,1);Picker.ConfigureSelectedMonitor;
    Check((Combo.ItemIndex=0) and (Combo.Items.Count=1) and (Native.Applied.NativeId=22),'Unplug fallback to current primary');
    Check(Pos('is no longer attached',Native.Logs)>0,'Unplug reason logged');
    Check(ReadPreference='display 1200x1920 at -1200,-300','Automatic fallback must not overwrite user preference');
    NewPicker;Check(Native.Applied.NativeId=22,'Missing remembered display startup fallback');
    Store('broken display preference');NewPicker;
    Check((Native.Applied.NativeId=22) and (Pos('not in a form',Native.Logs)>0),'Malformed preference fallback');
    SetLength(Native.Attached,2);Native.Attached[1]:=Old;NewPicker;
    Store(FormatRememberedDisplay(Native.Applied.Region));Before:=Native.ApplyCount;
    Native.FailApply:=True;Combo.ItemIndex:=1;Picker.SelectionChanged(Combo);
    Check((Native.ApplyCount=Before) and (ReadPreference=FormatRememberedDisplay(Native.Attached[0].Region)),
      'Failed platform selection must not overwrite saved preference');
    Check(Pos('could not be changed: fixture failure',Native.Logs)>0,'Apply failure logged');Native.FailApply:=False;
    Native.Attached:=nil;
    try Picker.ConfigureSelectedMonitor;raise Exception.Create('No-display capture accepted');
    except on E:Exception do Check(E.Message='No screen is attached to capture','No display guard');end;
    Picker.PopulateMonitorList;Check(Combo.Items.Count=0,'Empty list');
    WriteLn('PASS shared monitor selection: primary, Retina/portrait geometry, settings.json, reorder, unplug, native ID refresh, active/session guards and failures');
  finally
    if Assigned(F) then Combo.OnChange:=nil;
    Picker.Free;Saved.Free;Native.Free;F.Free;
  end;
end;
end.
