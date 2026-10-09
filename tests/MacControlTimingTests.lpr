program MacControlTimingTests;
{$mode objfpc}{$H+}{$interfaces corba}
uses cthreads,SysUtils,Classes,LetsAssistEventTiming,LetsAssistCrypto,MacFileCredential,
  MacDeviceIdentity,MacSessionTransport,LetsAssistTransportIntf;
type
  TObserver=class(TObject,ILetsAssistTransportObserver)
    Owner:TThreadID;Bytes:QWord;
    procedure TransportStateChanged(State:TTransportState;const Detail:string);
    procedure TransportDataReceived(const Data:TBytes);
  end;
procedure Check(Value:Boolean;const Text:string);
begin if not Value then raise Exception.Create(Text);end;
procedure TObserver.TransportStateChanged(State:TTransportState;const Detail:string);
begin Check(GetCurrentThreadID=Owner,'State escaped owner thread');end;
procedure TObserver.TransportDataReceived(const Data:TBytes);
var I:Integer;
begin
  Check(GetCurrentThreadID=Owner,'Data escaped owner thread');
  for I:=0 to High(Data) do begin
    Check(Data[I]=Byte(Bytes mod 251),'Control payload altered/reordered');Inc(Bytes);
  end;
end;
var Crypto:TOpaqueCryptoLibrary;Credential:TMacFileCredential;RX,TX:TMacSessionTransport;
    Observer:TObserver;D:TBytes;W,G:TEventTimingWindow;S:TControlTransportStatistics;
    Deadline:QWord;Pass,I,J:Integer;
begin
  try
    Check(ParamCount=3,'Expected runtime, private fixture directory, loopback port');
    Crypto:=TOpaqueCryptoLibrary.Create(ParamStr(1)+'/libletsassist_crypto.dylib');
    Credential:=EnsureMacDeviceIdentity(ParamStr(2),Crypto);
    RX:=TMacSessionTransport.Create(nil,ParamStr(1)+'/libmsquic.dylib',Credential,True);
    TX:=TMacSessionTransport.Create(nil,ParamStr(1)+'/libmsquic.dylib',nil,True);
    Observer:=TObserver.Create;Observer.Owner:=GetCurrentThreadID;RX.SetObserver(Observer);
    try
      for Pass:=1 to 2 do begin
        Observer.Bytes:=0;RX.StartListener(StrToInt(ParamStr(3)));TX.Connect('127.0.0.1',StrToInt(ParamStr(3)));
        Deadline:=GetTickCount64+10000;
        repeat RX.Pump;TX.Pump;Sleep(1);
        until (TX.State=tsConnected) or (GetTickCount64>=Deadline);
        Check(TX.State=tsConnected,'Loopback connection failed');
        RX.TakeControlReceiveTiming;RX.TakeControlDispatchTiming;
        SetLength(D,64);
        for I:=0 to 499 do begin
          for J:=0 to High(D) do D[J]:=(I*Length(D)+J) mod 251;
          TX.Send(D);
        end;
        Sleep(100);Check(Observer.Bytes=0,'Native callback dispatched controller directly');
        G:=RX.TakeControlDispatchTiming;Check(G.Events=0,'Dispatch recorded before owner pump');
        Deadline:=GetTickCount64+10000;
        repeat RX.Pump;TX.Pump;Sleep(1);
        until (Observer.Bytes=32000) or (GetTickCount64>=Deadline);
        Check(Observer.Bytes=32000,'Diagnostic instrumentation stalled or lost stream bytes');
        Sleep(10);W:=RX.TakeControlReceiveTiming;G:=RX.TakeControlDispatchTiming;
        Check((W.Events>0) and (W.Bytes=32000) and (W.Calls=W.Events),'Native callback count/bytes/duration mismatch');
        Check((G.Events=W.Events) and (G.Bytes=W.Bytes) and (G.Calls=G.Events),'Owner stage does not match native callback chunks');
        Check(RX.TakeControlReceiveTiming.Events=0,'Native window was not consumed');
        Check(RX.TakeControlDispatchTiming.Events=0,'GUI window was not consumed');
        W:=TX.TakeControlCompletionTiming;
        Check((W.Events=500) and (W.Calls=500) and (W.Bytes=32000),'Per-window send completion accounting mismatch');
        Check(TX.TakeControlCompletionTiming.Events=0,'Completion window was not consumed');
        S:=TX.ControlSendStatistics;
        Check((S.SubmittedBytes=32000) and (S.CompletedBytes=32000) and (S.PendingBytes=0),'Existing send accounting changed');
        WriteLn(EventTimingText('fixture QUIC receive',W));
        WriteLn(EventTimingText('fixture GUI dispatch',G));
        RX.Stop;TX.Stop;RX.Pump;TX.Pump;
        Check(RX.TakeControlReceiveTiming.Events=0,'Native stage leaked across stop');
        Check(TX.TakeControlCompletionTiming.Events=0,'Completion stage leaked across stop');
        Check(RX.TakeControlDispatchTiming.Events=0,'Owner stage leaked across stop');
      end;
      WriteLn('PASS genuine MsQuic: two connections, 500 sends, exact ordered bytes, owner-thread dispatch, timing consume/reset, unchanged send accounting');
    finally RX.SetObserver(nil);RX.Free;TX.Free;Observer.Free;Credential.Free;Crypto.Free;end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
