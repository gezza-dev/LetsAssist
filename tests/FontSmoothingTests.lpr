program FontSmoothingTests;
{$mode objfpc}{$H+}
uses Classes,SysUtils,WindowsFontSmoothing,LetsAssistSettingsStore,LetsAssistScreenSharingSettings,LetsAssistCaptureIntf;
type
  TFake=class(TInterfacedObject,IFontSmoothingBackend)
    State:TFontSmoothingState;
    Scope:string;
    Changes:Integer;
    Redraws,RedrawnKind:Cardinal;
    FailRestore,FailApply:Boolean;
    function ReadState:TFontSmoothingState;
    procedure SetKind(Kind:Cardinal);
    function RequestRedraw:ICaptureStartupGate;
    function LogonScope:string;
  end;
function TFake.ReadState:TFontSmoothingState;begin Result:=State;end;
function TFake.LogonScope:string;begin Result:=Scope;end;
function TFake.RequestRedraw:ICaptureStartupGate;
begin Inc(Redraws);RedrawnKind:=State.Kind;Result:=nil;end;
procedure TFake.SetKind(Kind:Cardinal);
begin
  if (FailRestore and (Kind=FONT_CLEARTYPE)) or (FailApply and (Kind=FONT_STANDARD)) then raise Exception.Create('fixture failure');
  State.Kind:=Kind;Inc(Changes);
end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
var Dir:string;ID:TGUID;F:TFake;B:IFontSmoothingBackend;G,Other:TFontSmoothingGuard;
  Raised:Boolean;L,Backup:TStringList;Before:Integer;Native,After:TFontSmoothingState;
begin
  CreateGUID(ID);Dir:='artifacts/font-smoothing-test-'+GUIDToString(ID);
  EnableUnifiedSettings(Dir);
  Check(LoadGrayscaleFontSmoothing(Dir),'Preference default is not enabled');
  SaveGrayscaleFontSmoothing(Dir,False);
  Check(not LoadGrayscaleFontSmoothing(Dir),'Disabled preference was not saved');
  SaveGrayscaleFontSmoothing(Dir,True);
  Check(LoadGrayscaleFontSmoothing(Dir),'Enabled preference was not saved');
  F:=TFake.Create;B:=F;F.Scope:='fixture-'+GUIDToString(ID);
  F.State.Enabled:=True;F.State.Kind:=FONT_CLEARTYPE;
  G:=TFontSmoothingGuard.Create(Dir,B);G.Apply;G.Apply;
  Check(G.Pending and (F.State.Kind=FONT_STANDARD) and (F.Changes=1),'Apply is not idempotent');
  Check((F.Redraws=1) and (F.RedrawnKind=FONT_STANDARD),'Redraw did not follow grayscale change');
  Raised:=False;Other:=nil;
  try Other:=TFontSmoothingGuard.Create(Dir,B);except Raised:=True;end;
  Other.Free;
  Check(Raised and (F.State.Kind=FONT_STANDARD),'Second instance affected the active owner');
  G.Restore;Check(not G.Pending and (F.State.Kind=FONT_CLEARTYPE),'Normal restoration failed');G.Free;
  Check((F.Redraws=2) and (F.RedrawnKind=FONT_CLEARTYPE),'Restored text was not redrawn');
  Before:=F.Changes;F.State.Kind:=FONT_STANDARD;
  G:=TFontSmoothingGuard.Create(Dir,B);G.Apply;G.Free;
  Check((F.Changes=Before) and (F.State.Kind=FONT_STANDARD),'Existing grayscale was changed');
  F.State.Enabled:=False;F.State.Kind:=FONT_CLEARTYPE;
  G:=TFontSmoothingGuard.Create(Dir,B);G.Apply;G.Free;
  Check(not F.State.Enabled and (F.Changes=Before),'Disabled smoothing was changed');
  Check(F.Redraws=2,'No-op smoothing requested a redraw');
  F.State.Enabled:=True;
  G:=TFontSmoothingGuard.Create(Dir,B);F.FailApply:=True;Raised:=False;
  try G.Apply;except Raised:=True;end;
  Check(Raised and G.Pending and (F.State.Kind=FONT_CLEARTYPE),'Failed apply was not recoverable');
  F.FailApply:=False;G.Restore;G.Free;
  G:=TFontSmoothingGuard.Create(Dir,B);G.Apply;F.FailRestore:=True;G.Free;
  Check(F.State.Kind=FONT_STANDARD,'Fixture did not leave a pending recovery');
  F.FailRestore:=False;G:=TFontSmoothingGuard.Create(Dir,B);
  Check(G.Pending,'Recovery was lost after failed shutdown');
  G.Restore;Check(F.State.Kind=FONT_CLEARTYPE,'Startup recovery failed');G.Free;
  G:=TFontSmoothingGuard.Create(Dir,B);G.Apply;
  F.State.Enabled:=False;Before:=F.Changes;G.Restore;G.Free;
  Check(not F.State.Enabled and (F.Changes=Before),'User change was overwritten');
  F.State.Enabled:=True;F.State.Kind:=FONT_CLEARTYPE;
  G:=TFontSmoothingGuard.Create(Dir,B);G.Apply;F.FailRestore:=True;G.Free;
  F.FailRestore:=False;F.Scope:=F.Scope+'-new-logon';Before:=F.Changes;
  G:=TFontSmoothingGuard.Create(Dir,B);G.Restore;G.Free;
  Check(F.Changes=Before,'Stale recovery changed a different logon');
  F.State.Kind:=FONT_CLEARTYPE;
  G:=TFontSmoothingGuard.Create(Dir,B);Before:=F.Changes;
  Backup:=TStringList.Create;L:=TStringList.Create;
  try
    Backup.LoadFromFile(Dir+'/settings.json');L.Text:='invalid JSON';L.SaveToFile(Dir+'/settings.json');
    Raised:=False;try G.Apply;except Raised:=True;end;
    Check(Raised and not G.Pending and (F.Changes=Before),'Changed desktop before journal was durable');
    Backup.SaveToFile(Dir+'/settings.json');
    ReadSettings(Dir+'/font-smoothing-recovery.txt',L);
    Check((L.Count=4) and SameText(L[0],'False'),'Journal not cleared');
  finally Backup.Free;L.Free;G.Free;end;
  Check(not FileExists(Dir+'/font-smoothing-recovery.txt') and not FileExists(Dir+'/screen-sharing-v1.txt'),'Settings escaped unified JSON');
  B:=nil;
  if ParamStr(1)='--native-probe' then begin
    B:=CreateSystemFontSmoothingBackend;Native:=B.ReadState;
    Check(B.LogonScope<>'','Native logon scope unavailable');
    WriteLn('Native read-only probe: enabled=',Native.Enabled,' type=',Native.Kind);
  end;
  if ParamStr(1)='--native-cycle' then begin
    B:=CreateSystemFontSmoothingBackend;Native:=B.ReadState;
    G:=TFontSmoothingGuard.Create(Dir,B);
    try
      G.Restore;G.Apply;After:=B.ReadState;
      if Native.Enabled and (Native.Kind=FONT_CLEARTYPE) then
        Check(G.Pending and (After.Kind=FONT_STANDARD),'Native grayscale was not applied')
      else Check(not G.Pending,'Native inactive smoothing was changed');
    finally G.Free;end;
    After:=B.ReadState;
    Check((After.Enabled=Native.Enabled) and (After.Kind=Native.Kind),'Native original state was not restored');
    WriteLn('Native apply/restore cycle passed; original enabled=',Native.Enabled,' type=',Native.Kind);
  end;
  WriteLn('PASS font smoothing: default/persistence, original state, failure/restart, competing owner, stale logon, user change, journal-before-change.');
end.
