program WinHttpCancellationTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, WindowsWinHttpTransport, LetsAssistRendezvousIntf;

type
  TRequestWorker = class(TThread)
  public
    Transport: IRendezvousTransport;
    Url: string;
    PostRequest: Boolean;
    Accepted: Boolean;
    procedure Execute; override;
  end;

procedure TRequestWorker.Execute;
var Response: UTF8String; Socket: IRendezvousSocket;
begin
  if PostRequest then Accepted := Transport.Post(Url, Response) <> 0
  else
  begin
    Socket := Transport.OpenSocket(Url);
    Accepted := Assigned(Socket);
    if Assigned(Socket) then Socket.Abort;
  end;
end;

procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;

var Worker: TRequestWorker; Transport: IRendezvousTransport;
  Started: QWord; I: Integer; Marker: string;
begin
  try
    for I := 1 to 3 do
    begin
      Transport := TWindowsWinHttpTransport.Create('LetsAssist cancellation test',True,16384,5000);
      Worker := TRequestWorker.Create(True);
      Worker.Transport := Transport;
      Worker.Url := ParamStr(1)+'/'+IntToStr(I);
      Worker.PostRequest := I = 2;
      Marker := ParamStr(2) + IntToStr(I);
      try
        Worker.Start;
        Started := GetTickCount64;
        while not FileExists(Marker) and not Worker.Finished and
          (GetTickCount64 - Started < 10000) do Sleep(10);
        Check(FileExists(Marker), 'Local server did not receive request');
        Started := GetTickCount64;
        if I <> 3 then Transport.Cancel;
        Check(GetTickCount64 - Started < 100, 'Cancellation blocked caller');
        while not Worker.Finished and (GetTickCount64 - Started < 12000) do Sleep(10);
        Check(Worker.Finished, 'Cancelled request did not return');
        WriteLn('Request completion after cancel/wait: ',GetTickCount64-Started,' ms');
        if I<>3 then Check(GetTickCount64-Started<11000,
          'Unavailable rendezvous exceeded its bounded shutdown wait');
        Worker.WaitFor;
        Check(Worker.Accepted = (I = 3), 'Incorrect acceptance of delayed response');
        Transport.Cancel;
        Check(not Assigned(Transport.OpenSocket(ParamStr(1))),
          'Cancelled transport started another connection');
        WriteLn('Native WinHTTP cancellation/upgrade case ', I, ': OK');
      finally Worker.WaitFor; Worker.Free; end;
    end;
  except
    on E: Exception do begin WriteLn(E.ClassName, ': ', E.Message); Halt(1); end;
  end;
end.
