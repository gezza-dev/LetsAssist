program MacTransportPumpTests;
{$mode objfpc}{$H+}{$interfaces corba}
uses cthreads, Interfaces, Forms, Classes, SysUtils, MacSessionTransport,
  MacTransportPump, LetsAssistTransportIntf, LetsAssistEventTiming;
type
  TObserver = class(TObject, ILetsAssistTransportObserver)
    Transport: TMacSessionTransport;
    Owner: TThreadID;
    Count, NextValue, StateCount, Depth, MaxDepth: Integer;
    Nest,StopDuringData: Boolean;
    procedure TransportStateChanged(State: TTransportState; const Detail: string);
    procedure TransportDataReceived(const Data: TBytes);
  end;
  TProducer = class(TThread)
    Transport: TMacSessionTransport;
    Count: Integer;
    Interval: Cardinal;
    procedure Execute; override;
  end;
procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;
procedure TObserver.TransportStateChanged(State: TTransportState; const Detail: string);
begin
  Check(GetCurrentThreadID=Owner,'State handler escaped owner thread');
  Inc(StateCount);
end;
procedure TObserver.TransportDataReceived(const Data: TBytes);
var Extra: TBytes;
begin
  Check(GetCurrentThreadID=Owner,'Control handler escaped owner thread');
  Inc(Depth); if Depth>MaxDepth then MaxDepth:=Depth;
  try
    Check((Length(Data)=2) and (Data[0]+256*Data[1]=NextValue),'Reordered or stale event');
    Inc(NextValue); Inc(Count);
    if StopDuringData then begin StopDuringData:=False;Transport.Stop;end;
    if Nest then
    begin
      Nest:=False; SetLength(Extra,2); Extra[0]:=1;Extra[1]:=0;
      Transport.TransportDataReceived(Extra);
      Application.ProcessMessages; { Reentrant LCL callback must not nest Pump. }
      Check(Count=1,'Nested event loop injected a later batch recursively');
    end;
  finally Dec(Depth); end;
end;
procedure TProducer.Execute;
var I: Integer; Data: TBytes;
begin
  SetLength(Data,2);
  for I:=0 to Count-1 do
  begin
    Data[0]:=I mod 256;Data[1]:=I div 256;
    Transport.TransportDataReceived(Data);
    if Interval<>0 then Sleep(Interval);
  end;
end;
procedure WaitMessages(Observer: TObserver; Count: Integer);
var Deadline: QWord;
begin
  Deadline:=GetTickCount64+2000;
  repeat Application.ProcessMessages;Sleep(1);
  until (Observer.Count=Count) or (GetTickCount64>=Deadline);
  Check(Observer.Count=Count,'Owner notification did not drain the queue');
end;
var Transport:TMacSessionTransport; Wake:TMacTransportPump;
    Observer:TObserver; Producer:TProducer; Data:TBytes;
    Stats:TMacTransportQueueStatistics;Cycle:Integer;
    Deadline:QWord;Timing:TEventTimingWindow;
begin
  try
    Check(ParamCount=1,'Expected private runtime directory');Application.Initialize;
    begin
      Transport:=TMacSessionTransport.Create(nil,ParamStr(1)+{$IFDEF LINUX}'/libmsquic.so'{$ELSE}'/libmsquic.dylib'{$ENDIF},nil,True);
      Observer:=TObserver.Create;Observer.Owner:=GetCurrentThreadID;Observer.Transport:=Transport;
      Transport.SetObserver(Observer);Wake:=TMacTransportPump.Create(Transport);
      try
        Producer:=TProducer.Create(True);Producer.Transport:=Transport;Producer.Count:=1000;
        Producer.Start;Producer.WaitFor;Producer.Free;
        Check(Observer.Count=0,'Producer called controller directly');
        Check(Wake.PostedCalls=1,'More than one pending wake for a burst');
        WaitMessages(Observer,1000);
        Stats:=Transport.TakeQueueStatistics;
        Check((Stats.Enqueued=1000) and (Stats.Dispatched=1000) and (Stats.Batches=1),'Burst not drained as a single batch');
        Check(Observer.MaxDepth=1,'Recursive dispatch');
        Timing:=Transport.TakeControlDispatchTiming;
        Check((Timing.Events=1000) and (Timing.Bytes=2000) and (Timing.Calls=1000),'Diagnostic stage must cover exactly the drained data events');
        Check(Transport.TakeControlDispatchTiming.Events=0,'Owner diagnostic stage did not consume its window');
        for Cycle:=1 to 5 do
        begin
          Observer.NextValue:=0;Observer.Count:=0;
          SetLength(Data,2);Data[0]:=255;Data[1]:=255;
          Transport.TransportDataReceived(Data);Transport.Stop;
          Data[0]:=0;Data[1]:=0;Transport.TransportDataReceived(Data);
          WaitMessages(Observer,1);
          Check(Observer.Count=1,'Canceled event reached new generation');
        end;
        Observer.Count:=0;Observer.NextValue:=0;Observer.Nest:=True;
        Data[0]:=0;Transport.TransportDataReceived(Data);
        WaitMessages(Observer,2);
        Check((Observer.Count=2) and (Observer.MaxDepth=1),'Reentrant dispatch changed FIFO');
        Observer.Count:=0;Observer.NextValue:=0;
        Transport.TakeQueueStatistics;
        Producer:=TProducer.Create(True);Producer.Transport:=Transport;
        Producer.Count:=120;Producer.Interval:=3;Producer.Start;
        Deadline:=GetTickCount64+3000;
        repeat
          Application.ProcessMessages;
          Sleep(1);
        until (Observer.Count=120) or (GetTickCount64>=Deadline);
        Producer.WaitFor;Producer.Free;
        Check(Observer.Count=120,'Cadenced input events lost');
        Stats:=Transport.TakeQueueStatistics;
        WriteLn('QUEUE dispatch=',Stats.Dispatched,
          ' batches=',Stats.Batches,' max-batch=',Stats.MaxBatch,
          ' wait-mean-ms=',Stats.WaitTotalMs/Stats.Dispatched:0:3,
          ' wait-max-ms=',Stats.WaitMaxMs);
        Observer.Count:=2;Observer.NextValue:=2;
        { Queue a wake then detach/delete the adapter while transport still lives. }
        Data[0]:=2;Transport.TransportDataReceived(Data);FreeAndNil(Wake);
        Application.ProcessMessages;Check(Observer.Count=2,'Callback survived adapter destruction');
        Transport.Pump;Check(Observer.Count=3,'Timer fallback lost queued event');
        Observer.Count:=0;Observer.NextValue:=0;Observer.StopDuringData:=True;
        Data[0]:=0;Transport.TransportDataReceived(Data);
        Data[0]:=1;Transport.TransportDataReceived(Data);Transport.Pump;
        Check(Observer.Count=1,'A stop during dispatch must cancel the remainder of the old batch');
        Timing:=Transport.TakeControlDispatchTiming;
        Check((Timing.Events=0) and (Timing.Calls=0),'Old observer call cost leaked into the next generation');
        WriteLn('PASS worker burst, owner thread, FIFO, cancellation/generation, nested loop and pending destruction');
      finally Wake.Free;Transport.SetObserver(nil);Observer.Free;Transport.Free;end;
    end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
