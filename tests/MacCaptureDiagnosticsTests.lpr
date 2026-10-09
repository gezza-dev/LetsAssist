program MacCaptureDiagnosticsTests;
{$mode objfpc}{$H+}
uses cthreads,SysUtils,Classes,MacScreenCapture,LetsAssistCaptureIntf,LetsAssistLog;
type
  TTestLogger=class(TObject,ILogger)
    Lines:TStringList;
    Fail:Boolean;
    procedure Log(Level:TLogLevel;const Text:string);
  end;
  THandle=function:Pointer;cdecl;
  TRead=function(Handle:Pointer;out D:TMacCaptureDiagnostics;Capacity:Cardinal):LongInt;cdecl;
procedure TTestLogger.Log(Level:TLogLevel;const Text:string);
begin
  if Fail then raise Exception.Create('Injected diagnostic logger error');
  Lines.Add(Text);
end;
procedure Check(Value:Boolean;const Text:string);
begin if not Value then raise Exception.Create(Text);end;
var Native:TMacCaptureAccess;Capture:TMacScreenCapture;Logger:TTestLogger;
    Frame:TCaptureFrame;Handle:THandle;Read:TRead;D:TMacCaptureDiagnostics;
begin
  try
    Check(SizeOf(TMacCaptureDiagnostics)=848,'Diagnostic record layout must match native ABI');
    Logger:=TTestLogger.Create;Logger.Lines:=TStringList.Create;
    Native:=TMacCaptureAccess.Create(ParamStr(1));
    try
      Capture:=TMacScreenCapture.Create(Native,1,60,False,0,Logger);
      try
        Capture.Start;
        Check(not Capture.CaptureFrame(Frame),'Fixture must not generate video');
        Check(Logger.Lines.Count=0,'Diagnostic logging must be throttled');
        Sleep(1100);
        Check(not Capture.CaptureFrame(Frame),'Diagnostics must not manufacture a frame');
        if ParamStr(2)='absent' then
          Check(Logger.Lines.Count=0,'Older runtime must work without optional export')
        else begin
          Check(Logger.Lines.Count=6,'Expected six independent native diagnostic lines');
          Check(Pos('acquired/empty/errors/notify 0/2/0/0',Logger.Lines[0])>0,'Snapshot counts or native layout mismatch');
          Check(Pos('source 640x480 target 640x480 requested-fps 60 pool 5 scale/content 2.000/0.500',Logger.Lines[0])>0,
            'Native geometry fields must cross the ABI unchanged');
          Check(Pos('arrival gap',Logger.Lines[1])>0,'Arrival histogram missing');
          Check(Pos('clock observations only',Logger.Lines[5])>0,'PTS clock domain must not be asserted');
          Handle:=THandle(Native.Symbol('la_test_capture_handle'));
          Read:=TRead(Native.Symbol('la_capture_diagnostics'));
          Check(Read(Handle(),D,SizeOf(D))=0,'Optional native diagnostic read failed');
          Check((D.Empty=0) and (D.SourceWidth=640),'Read must consume only counters, retaining geometry');
          Logger.Fail:=True;Sleep(1100);
          Check(not Capture.CaptureFrame(Frame),'Logger failure must not alter empty capture result');
        end;
        Check(Capture.IsActive,'Reading diagnostics must not stop capture');
        Capture.Stop;Check(not Capture.IsActive,'Capture stop changed');
      finally Capture.Free;end;
    finally Native.Free;Logger.Lines.Free;Logger.Free;end;
    WriteLn('PASS Pascal capture diagnostics: ABI848, native counts/geometry, worker logging throttle, empty source, optional legacy runtime');
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
