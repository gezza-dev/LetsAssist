program MacCaptureMonitorTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Interfaces, CocoaAll, Forms, SysUtils, CaptureMonitorSelectionChecks,
  MacScreenCapture, LetsAssistDisplayPreference, LetsAssistRemoteInputIntf;
procedure Check(Value:Boolean;const Message:string);
begin if not Value then raise Exception.Create(Message);end;
var Native:TMacCaptureAccess;Displays:TMacCaptureDisplays;Selection:TCaptureDisplayList;
  Injector:TMacRemoteInputInjector;Input:IRemoteInputInjector;I,PrimaryCount:Integer;
begin
  Application.Initialize;
  try
    RunCaptureMonitorSelectionChecks(ParamStr(1));
    Native:=TMacCaptureAccess.Create(ParamStr(2));
    try
      Displays:=Native.Displays;Selection:=Native.CaptureDisplays;PrimaryCount:=0;
      Check((Length(Displays)>0) and (Length(Displays)=Length(Selection)),'Native display enumeration');
      for I:=0 to High(Displays) do begin
        Check((Displays[I].ID=Selection[I].NativeId) and
          (Displays[I].Width=Selection[I].Region.Width) and (Displays[I].Height=Selection[I].Region.Height) and
          (Displays[I].Left=Selection[I].Region.Left) and (Displays[I].Top=Selection[I].Region.Top),'Native metadata adapter');
        if Displays[I].Primary then Inc(PrimaryCount);
        Injector:=TMacRemoteInputInjector.Create(Native,Displays[I].ID);Input:=Injector;
        Injector.SetTargetDisplay(Displays[I].ID);Check(not Input.IsEnabled,'Selection must not enable input');
        try Injector.SetTargetDisplay(High(Cardinal));raise Exception.Create('Invalid display accepted');
        except on E:Exception do Check(E.Message='Capture display is unavailable','Invalid native display guard');end;
        Input:=nil;
      end;
      Check(PrimaryCount=1,'Exactly one native primary');
      WriteLn('PASS native enumeration, capture output dimensions, primary, disabled input retarget and invalid display (',Length(Displays),' attached display(s))');
    finally Native.Free;end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
