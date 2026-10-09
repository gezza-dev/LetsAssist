program MacInputDiagnosticsTests;
{$mode objfpc}{$H+}
uses cthreads,SysUtils,Classes,MacScreenCapture,LetsAssistRemoteInputIntf,LetsAssistLog;
type
  TLogger=class(TObject,ILogger)
    Lines:TStringList;Fail:Boolean;
    procedure Log(Level:TLogLevel;const Text:string);
  end;
procedure TLogger.Log(Level:TLogLevel;const Text:string);
begin if Fail then raise Exception.Create('fixture log failure');Lines.Add(Text);end;
procedure Check(Value:Boolean;const Text:string);
begin if not Value then raise Exception.Create(Text);end;
var Native:TMacCaptureAccess;Input:TMacRemoteInputInjector;Logger:TLogger;
    E:TRemoteInputEvent;StartTick:QWord;Text:string;Raised:Boolean;
begin
  try
    Logger:=TLogger.Create;Logger.Lines:=TStringList.Create;
    Native:=TMacCaptureAccess.Create(ParamStr(1));
    Input:=TMacRemoteInputInjector.Create(Native,1);
    try
      E:=Default(TRemoteInputEvent);E.Kind:=riekPointerMove;E.CodePoint:=1;
      Input.Inject(E);Input.LogStatistics(Logger);
      Check(Logger.Lines.Count=0,'Disabled injection must remain blocked');
      Input.SetEnabled(True);StartTick:=GetTickCount64;Input.Inject(E);
      Check(GetTickCount64-StartTick>=25,'Fixture must model a slow native call');
      Input.LogStatistics(Logger);
      Check(Logger.Lines.Count=3,'Expected before-all, before-moves and legacy-after stages');
      Text:=Logger.Lines[0];
      Check(Pos('events=1',Text)>0,'Arrival counter missing');
      Check(Pos('calls=1',Text)>0,'Native call duration missing');
      Check(Pos('active-gaps=0',Text)>0,'First event must not inherit idle time');
      Text:=Copy(Text,Pos('call-mean/max-ms=',Text)+17,MaxInt);
      Text:=Copy(Text,Pos('/',Text)+1,Pos(';',Text)-Pos('/',Text)-1);
      Check(StrToInt(Text)>=25,'Duration must bracket the actual native call');
      Logger.Lines.Clear;Input.LogStatistics(Logger);
      Check(Logger.Lines.Count=0,'Read must consume all stage counters');
      Logger.Fail:=True;E.CodePoint:=0;Input.Inject(E);Input.LogStatistics(Logger);
      Check(Input.IsEnabled,'Logger failure must not revoke input');
      Logger.Fail:=False;Logger.Lines.Clear;
      Input.SetEnabled(False);Input.SetEnabled(True);Input.Inject(E);Input.LogStatistics(Logger);
      Check(Pos('active-gaps=0',Logger.Lines[0])>0,'Reconnection must reset injection baseline');
      E.CodePoint:=2;Raised:=False;
      try Input.Inject(E);except on E:Exception do Raised:=True;end;
      Check(Raised and not Input.IsEnabled,'Native permission failure must retain its existing error behavior');
      Input.LogStatistics(Logger);
      WriteLn('PASS real Pascal/native boundary: disabled gate, native duration, window consumption, logger failure, reconnect, permission failure');
    finally Input.Free;Native.Free;Logger.Lines.Free;Logger.Free;end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
