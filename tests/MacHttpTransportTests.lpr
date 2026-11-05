program MacHttpTransportTests;
{$mode objfpc}{$H+}{$codepage utf8}
uses cthreads, {$ifdef linux}cwstring,{$endif} Classes, SysUtils,
  {$ifdef linux}LetsAssistNativeHttpTransport,{$else}MacHttpTransport,{$endif} LetsAssistHttpIntf, LetsAssistRendezvousIntf;
{$ifdef linux}type TMacHttpTransport=TNativeHttpTransport;{$endif}
type TCancelThread=class(TThread)
  Target:IRendezvousTransport;
  procedure Execute;override;
end;
procedure TCancelThread.Execute;
begin Sleep(100);Target.Cancel;end;
procedure Check(V:Boolean;const Detail:string);
begin if not V then raise Exception.Create(Detail);end;
var T:IRendezvousTransport;H:IHttpClient;S:IRendezvousSocket;Response:UTF8String;
    Base,LibraryPath:string;Code:Integer;CancelThread:TCancelThread;Tick:QWord;I:Integer;
procedure NewTransport(Timeout:Cardinal=1500;Limit:Cardinal=4096);
begin H:=nil;T:=TMacHttpTransport.Create(LibraryPath,True,Limit,Timeout);
  Check(Supports(T,IHttpClient,H),'Missing HTTP interface');end;
begin
  try
    LibraryPath:=ParamStr(1);Base:=ParamStr(2);NewTransport;
    Code:=H.Send('POST',Base+'/echo','X-Probe: yes','Prova àèìòù',Response);
    Check((Code=200) and (Response=UTF8String('Prova àèìòù')),'UTF8 HTTP body/header round trip: '+H.LastError);
    Check(H.Send('GET',Base+'/denied','','',Response)=403,'HTTP refusal must retain status');
    Check(H.Send('GET',Base+'/redirect','Authorization: fake-test-token','',Response)=302,'Redirect followed');
    Check(H.Send('GET',Base+'/large','','',Response)=0,'Oversize response accepted');
    Check(H.LastError<>'','Oversize error missing');
    Check(H.Send('GET',Base+'/large-stream','','',Response)=0,'Oversize streamed response accepted');
    Check(H.Send('GET','http://example.com/','','',Response)=0,'Remote plaintext accepted');
    Check(H.Send('GET',StringReplace(Base,'127.0.0.1','localhost',[])+'/echo',
      'Authorization: fixture-only','',Response)=0,'Named-host plaintext HTTP accepted');
    S:=T.OpenSocket(StringReplace(Base,'127.0.0.1','localhost',[])+'/ws');
    Check(S<>nil,'Explicit ws relay hostname rejected: '+T.LastError);
    S.SendText('relay-hostname');
    Check((S.ReceiveText(1000,Response)=rrMessage) and (Response='relay-hostname'),
      'Named ws relay round trip');
    S.Close;S:=nil;
    Check(H.Send('BAD METHOD',Base+'/echo','','',Response)=0,'Invalid method accepted');
    Check(H.Send('GET',Base+'/echo','Bad Header: x','',Response)=0,'Invalid header accepted');
    Check(H.Send('GET',Base+'/echo'+#0+'suffix','','',Response)=0,'Null byte accepted');
    Check(T.OpenSocket(Base+'/denied')=nil,'HTTP refusal accepted as WebSocket');
    Check(T.OpenSocket(ParamStr(3)+'/ws')=nil,'Untrusted WebSocket TLS accepted');
    Check(H.Send('GET',ParamStr(3)+'/echo','','',Response)=0,'Untrusted TLS certificate accepted');
    for I:=1 to 3 do begin
      S:=T.OpenSocket(Base+'/ws');Check(S<>nil,'WebSocket open: '+T.LastError);
      Check(S.ReceiveText(20,Response)=rrTimeout,'Empty socket should time out');
      S.SendText('Ciao à');Check(S.LastError='','WebSocket send');
      Check((S.ReceiveText(1000,Response)=rrMessage) and (Response=UTF8String('Ciao à')),'Fragmented UTF8/ping round trip');
      S.SendText('');
      Check((S.ReceiveText(1000,Response)=rrMessage) and (Response=''),'Empty WebSocket message lost');
      Check(S.ReceiveText(20,Response)=rrTimeout,'Read after message should time out');
      S.Close;Check(S.ReceiveText(20,Response)=rrClosed,'Closed socket remained readable');S:=nil;
    end;
    S:=T.OpenSocket(Base+'/binary');Check(S<>nil,'binary fixture');
    Check(S.ReceiveText(1000,Response)=rrClosed,'Binary frame accepted');S:=nil;
    S:=T.OpenSocket(Base+'/oversize');Check(S<>nil,'oversize fixture');
    Check(S.ReceiveText(1000,Response)=rrClosed,'Oversized frame accepted');S:=nil;
    S:=T.OpenSocket(Base+'/ws');Check(S<>nil,'oversize send fixture');
    S.SendText(StringOfChar('x',4097));Check(S.LastError<>'','Oversize send accepted');S:=nil;
    NewTransport(150);Tick:=GetTickCount64;
    Check(T.OpenSocket(Base+'/slow')=nil,'Handshake timeout ignored');
    Check(GetTickCount64-Tick<1500,'Handshake timeout too slow');
    Tick:=GetTickCount64;
    Check(H.Send('GET',Base+'/slow','','',Response)=0,'HTTP timeout ignored');
    Check(GetTickCount64-Tick<1500,'HTTP timeout too slow');
    NewTransport;CancelThread:=TCancelThread.Create(True);CancelThread.Target:=T;
    Tick:=GetTickCount64;CancelThread.Start;
    Check(H.Send('GET',Base+'/slow','','',Response)=0,'HTTP cancellation ignored');
    CancelThread.WaitFor;CancelThread.Free;
    Check(GetTickCount64-Tick<1000,'HTTP cancellation too slow');
    Check(T.OpenSocket(Base+'/ws')=nil,'Socket opened after permanent cancel');
    NewTransport;S:=T.OpenSocket(Base+'/ws');Check(S<>nil,'cancel WS fixture');
    CancelThread:=TCancelThread.Create(True);CancelThread.Target:=T;Tick:=GetTickCount64;CancelThread.Start;
    Check(S.ReceiveText(10000,Response)=rrClosed,'WebSocket cancellation ignored');
    CancelThread.WaitFor;CancelThread.Free;Check(GetTickCount64-Tick<1000,'WebSocket cancellation too slow');
    S:=nil;H:=nil;T:=nil;
    WriteLn('PASS: HTTP UTF8/status/redirect/limits, untrusted TLS, WebSocket fragmentation/ping/timeout/close/binary/limits, cancellation and reconnect');
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
