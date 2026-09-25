program MacQuicEpipeTests;
{$mode objfpc}{$H+}{$interfaces corba}
uses cthreads, SysUtils, Dynlibs, BaseUnix, LetsAssistCrypto, LetsAssistProtocol,
  LetsAssistSession, LetsAssistTransportIntf, MacFileCredential,
  MacSessionTransport, MacDialRetry;
type
  TArm = procedure(Error, Count: LongInt; Port: Word); cdecl;
  TInjected = function: LongInt; cdecl;
  { Forward the real queued transport events to the real session controller.
    Apply the same pre-password retry policy used by MainForm. }
  TObserver = class(TObject, ILetsAssistTransportObserver)
    Session: TSessionController;
    Retry: TMacDialRetry;
    Closed: Integer;
    procedure TransportStateChanged(State: TTransportState; const Detail: string);
    procedure TransportDataReceived(const Data: TBytes);
  end;
procedure TObserver.TransportStateChanged(State: TTransportState; const Detail: string);
begin
  Session.TransportStateChanged(State, Detail);
  if Session.State = ssIdle then begin Inc(Closed); Retry.ConnectionClosed(GetTickCount64); end;
end;
procedure TObserver.TransportDataReceived(const Data: TBytes);
begin
  Session.TransportDataReceived(Data);
  if Session.State = ssAwaitingPassword then Retry.ReachedPeer;
end;
procedure Check(OK: Boolean; const Detail: string);
begin if not OK then raise Exception.Create(Detail); end;
var
  Crypto: TOpaqueCryptoLibrary;
  Credential: TMacFileCredential;
  ServerTransport, ClientTransport: TMacSessionTransport;
  Server, Client: TSessionController;
  Observer: TObserver;
  Hook: TLibHandle;
  Arm: TArm;
  Injected: TInjected;
  Started, Elapsed, VerifyUntil: QWord;
  Attempts, Port: Integer;
  Mode, Password: string;
begin
  try
    Check(ParamCount=5,'Expected MsQuic library, PEM, crypto library, fault library, mode');
    Mode:=ParamStr(5); Port:=45993;
    Check((Mode='once') or (Mode='always') or (Mode='cancel') or (Mode='eagain') or
      (Mode='established'),'Unknown scenario');
    Hook:=LoadLibrary(ParamStr(4)); Check(Hook<>NilHandle,'Fault library missing');
    Arm:=TArm(GetProcedureAddress(Hook,'LAQuicTestArm'));
    Injected:=TInjected(GetProcedureAddress(Hook,'LAQuicTestInjected'));
    Check(Assigned(Arm) and Assigned(Injected),'Fault exports missing');
    Crypto:=TOpaqueCryptoLibrary.Create(ParamStr(3));
    Credential:=TMacFileCredential.Create(ParamStr(2),ParamStr(2)+'.key');
    ServerTransport:=TMacSessionTransport.Create(nil,ParamStr(1),Credential,True);
    ClientTransport:=TMacSessionTransport.Create(nil,ParamStr(1),nil);
    Observer:=TObserver.Create; Observer.Retry:=TMacDialRetry.Create;
    Server:=TSessionController.Create(ServerTransport,nil,'Test receiver',Crypto);
    Client:=TSessionController.Create(ClientTransport,nil,'Test assistant',Crypto);
    Observer.Session:=Client; ClientTransport.SetObserver(Observer);
    try
      Password:=Crypto.GenerateTemporaryPassword;
      Server.Listen(Port,Password);
      if Mode='always' then Arm(ESysEPIPE,-1,Port)
      else if Mode='eagain' then Arm(ESysEAGAIN,1,Port)
      else if Mode='established' then Arm(0,0,Port)
      else Arm(ESysEPIPE,-2,Port);
      Observer.Retry.BeginAttempt; Attempts:=1; Started:=GetTickCount64;
      Client.Connect('127.0.0.1',Port);
      repeat
        ServerTransport.Pump; ClientTransport.Pump;
        if (Mode='cancel') and Observer.Retry.Pending then begin
          Observer.Retry.Cancel; ClientTransport.Stop; ClientTransport.Pump; Break;
        end;
        if Observer.Retry.Take(GetTickCount64) then begin
          Inc(Attempts); Client.Connect('127.0.0.1',Port);
        end;
        if Client.State=ssAwaitingPassword then Break;
        if (Mode='always') and (Observer.Closed=2) then Break;
        Sleep(2);
      until GetTickCount64-Started>3000;
      Elapsed:=GetTickCount64-Started;
      Check(Elapsed<3000,'Did not recover/close promptly (handshake timeout path)');
      if Mode='cancel' then begin
        VerifyUntil:=GetTickCount64+500;
        repeat
          ServerTransport.Pump; ClientTransport.Pump;
          Check(not Observer.Retry.Take(GetTickCount64),'Cancelled retry fired'); Sleep(2);
        until GetTickCount64>=VerifyUntil;
        Check((Attempts=1) and (Injected()>=1) and (Client.State=ssIdle),'Cancel regression');
      end else if Mode='always' then begin
        VerifyUntil:=GetTickCount64+500;
        repeat
          ServerTransport.Pump; ClientTransport.Pump;
          Check(not Observer.Retry.Take(GetTickCount64),'Third attempt scheduled'); Sleep(2);
        until GetTickCount64>=VerifyUntil;
        Check((Attempts=2) and (Injected()>=2) and (Client.State=ssIdle),'Unbounded failure retry');
      end else begin
        Check(Client.State=ssAwaitingPassword,'Password not reached');
        if Mode='once' then Check((Attempts=2) and (Injected()>=1),'No real first-socket EPIPE/retry');
        if Mode='eagain' then Check((Attempts=1) and (Injected()=1),'EAGAIN incorrectly aborted handshake');
        Client.SupplyTemporaryPassword(Password);
        VerifyUntil:=GetTickCount64+5000;
        repeat
          ServerTransport.Pump; ClientTransport.Pump;
          if Server.CanGrantConsent then Server.GrantConsent;
          Sleep(2);
        until (Client.State=ssReady) or (GetTickCount64>=VerifyUntil);
        Check(Client.State=ssReady,'Authenticated session failed after recovery');
        if Mode='established' then begin
          Arm(ESysEPIPE,1,Port); Client.Ping(42);
          VerifyUntil:=GetTickCount64+1500;
          repeat
            ServerTransport.Pump; ClientTransport.Pump;
            Check(Client.State=ssReady,'EPIPE closed an established session'); Sleep(2);
          until GetTickCount64>=VerifyUntil;
          Check((Injected()=1) and (Attempts=1),'Established-session fault not exercised');
        end;
        Client.Disconnect('test complete');
        VerifyUntil:=GetTickCount64+1000;
        repeat
          ServerTransport.Pump; ClientTransport.Pump;
          Check(not Observer.Retry.Take(GetTickCount64),'Retried after password'); Sleep(2);
        until (Client.State=ssIdle) or (GetTickCount64>=VerifyUntil);
      end;
      WriteLn('PASS: ',Mode,', attempts=',Attempts,', injected=',Injected(),', initial phase=',Elapsed,' ms');
    finally
      Arm(0,0,Port);
      ClientTransport.SetObserver(nil);
      Client.Free; Server.Free; ClientTransport.Free; ServerTransport.Free;
      Observer.Retry.Free; Observer.Free; Credential.Free; Crypto.Free;
      UnloadLibrary(Hook);
    end;
  except on E: Exception do begin WriteLn(StdErr,E.ClassName,': ',E.Message); Halt(1); end; end;
end.
