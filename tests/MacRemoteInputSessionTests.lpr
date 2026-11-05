program MacRemoteInputSessionTests;
{$mode objfpc}{$H+}{$codepage utf8}
{$interfaces com}
uses cthreads, {$IFDEF LINUX}cwstring,{$ENDIF} Interfaces, Forms, MacTransportPump, SysUtils, LetsAssistAutomaticSessionFlow, MacRemoteInput, LetsAssistRemoteInputIntf,
  LetsAssistCrypto, LetsAssistProtocol, LetsAssistSession, MacFileCredential,
  MacDeviceIdentity, MacSessionTransport;
type
  TRecorder=class(TInterfacedObject,IRemoteInputInjector)
    Enabled: Boolean;
    OwnerThread: TThreadID;
    Events: array of TRemoteInputEvent;
    procedure SetEnabled(Value: Boolean);
    function IsEnabled: Boolean;
    procedure Inject(const E: TRemoteInputEvent);
  end;
  TSender=class
    Session: TSessionController;
    procedure Send(const E: TRemoteInputEvent);
  end;
procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;
procedure TRecorder.SetEnabled(Value: Boolean);
begin Enabled:=Value; end;
function TRecorder.IsEnabled: Boolean;
begin Result:=Enabled; end;
procedure TRecorder.Inject(const E: TRemoteInputEvent);
begin
  Check(Enabled,'Injection before grant');
  Check(GetCurrentThreadID=OwnerThread,'Input injection escaped owner thread');
  SetLength(Events,Length(Events)+1); Events[High(Events)]:=E;
end;
procedure TSender.Send(const E: TRemoteInputEvent);
begin Session.SendRemoteInput(E); end;
var Crypto: TOpaqueCryptoLibrary; Credential: TMacFileCredential;
    ST,CT: TMacSessionTransport; Server,Client: TSessionController;
    Recorder: TRecorder; Injector: IRemoteInputInjector;
    Sender: TSender; Input: TMacRemoteInput; Password: string;
    Deadline: QWord; I,Cycle: Integer;
    Automatic,EventDriven,DenyNext,Denied:Boolean;LastClientState:TSessionState; ServerFlow,ClientFlow: TAutomaticSessionFlow;

var ReceiverWake, AssistantWake: TMacTransportPump;

procedure Pump;
begin
  Application.ProcessMessages;
  if Automatic and DenyNext and Server.CanGrantControl then begin
    Server.DenyControl('automatic-flow denial test');DenyNext:=False;Denied:=True;
  end;
  if Automatic then
    if EventDriven then begin
      { The Windows adapter calls these at the corresponding state/message
        events; exercise the same shared entry points on a real session. }
      if Server.State=ssAwaitingConsent then ServerFlow.AcceptSession(Server);
      if (Client.State=ssReady) and (LastClientState<>ssReady) then begin
        ClientFlow.Reset;ClientFlow.RequestControl(Client);
      end;
      LastClientState:=Client.State;
      if Server.CanGrantControl then ServerFlow.AcceptControl(Server);
    end else begin ServerFlow.Advance(Server);ClientFlow.Advance(Client);end;
  Sleep(2);
end;
procedure WaitState(S: TSessionController; State: TSessionState);
var Limit: QWord;
begin
  Limit:=GetTickCount64+15000;
  repeat Pump; if S.State=State then Exit; until GetTickCount64>=Limit;
  raise Exception.Create('Timeout: '+SessionStateName(S.State));
end;
procedure Request;
begin
  Client.RequestControl; Deadline:=GetTickCount64+15000;
  repeat Pump until Server.CanGrantControl or (GetTickCount64>=Deadline);
  Check(Server.CanGrantControl,'Control request missing');
end;
begin
  try
    Check(ParamCount=3,'Expected runtime directory, private test identity directory, port');
    Application.Initialize;
    Crypto:=TOpaqueCryptoLibrary.Create(IncludeTrailingPathDelimiter(ParamStr(1))+{$IFDEF LINUX}'libletsassist_crypto.so'{$ELSE}'libletsassist_crypto.dylib'{$ENDIF});
    Credential:=EnsureMacDeviceIdentity(ParamStr(2),Crypto);
    ST:=TMacSessionTransport.Create(nil,IncludeTrailingPathDelimiter(ParamStr(1))+{$IFDEF LINUX}'libmsquic.so'{$ELSE}'libmsquic.dylib'{$ENDIF},Credential,True);
    CT:=TMacSessionTransport.Create(nil,IncludeTrailingPathDelimiter(ParamStr(1))+{$IFDEF LINUX}'libmsquic.so'{$ELSE}'libmsquic.dylib'{$ENDIF},nil);

    ReceiverWake:=TMacTransportPump.Create(ST);AssistantWake:=TMacTransportPump.Create(CT);

    Recorder:=TRecorder.Create; Recorder.OwnerThread:=GetCurrentThreadID; Injector:=Recorder;
    Server:=TSessionController.Create(ST,nil,'Input test receiver',Crypto,nil,Injector,nil,False,False,nil,
      LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE);
    Client:=TSessionController.Create(CT,nil,'Mac input test assistant',Crypto,nil,nil,nil,False,False,nil,
      LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND);
    Sender:=TSender.Create; Sender.Session:=Client;
    Input:=TMacRemoteInput.Create; Input.OnInput:=@Sender.Send;
    Password:=Crypto.GenerateTemporaryPassword;
    Server.Listen(StrToInt(ParamStr(3)),Password); Client.Connect('127.0.0.1',StrToInt(ParamStr(3)));
    WaitState(Client,ssAwaitingPassword); Client.SupplyTemporaryPassword(Password);
    Deadline:=GetTickCount64+15000;
    repeat Pump until Server.CanGrantConsent or (GetTickCount64>=Deadline);
    Check(Server.CanGrantConsent,'Session consent missing'); Server.GrantConsent; WaitState(Client,ssReady);
    Check(not Client.CanSendRemoteInput and not Recorder.Enabled,'Session consent also granted control');
    Request; Server.DenyControl('test refusal');
    Deadline:=GetTickCount64+15000;
    repeat Pump until not Client.IsControlRequestPending or (GetTickCount64>=Deadline);
    Check(Client.CanRequestControl and not Client.CanSendRemoteInput,'Denial did not allow safe retry');
    Request; Server.GrantControl;
    Deadline:=GetTickCount64+15000;
    repeat Pump until Client.CanSendRemoteInput or (GetTickCount64>=Deadline);
    Check(Client.CanSendRemoteInput,'Control grant missing'); Input.SetPermission(True); Input.Capture;
    Input.PointerMove(32768,16384); Input.PointerButton(rpbLeft,True,False,False,False);
    Input.PointerButton(rpbLeft,False,False,False,False); Input.Wheel(-120);
    Input.KeyDown($41,False,False,False,False); Input.Text('à😀');
    Input.KeyDown($43,True,False,False,False); Input.Release;
    Deadline:=GetTickCount64+15000;
    repeat Pump until (Length(Recorder.Events)>=10) or (GetTickCount64>=Deadline);
    Check(Length(Recorder.Events)=10,'Wrong delivered input count');
    for I:=0 to High(Recorder.Events) do Check(Recorder.Events[I].Sequence=QWord(I),'Sequence gap');
    Check((Recorder.Events[0].NormalizedX=32768) and (Recorder.Events[0].NormalizedY=16384),'Pointer changed on wire');
    Check((Recorder.Events[4].CodePoint=$E0) and (Recorder.Events[5].CodePoint=$1F600),'Unicode changed on wire');
    Check((Recorder.Events[8].Action=riaRelease) and (Recorder.Events[9].Action=riaRelease),'Held shortcut not released');
    Server.RevokeControl('test revocation');
    Deadline:=GetTickCount64+15000;
    repeat Pump until not Client.CanSendRemoteInput or (GetTickCount64>=Deadline);
    Check(not Client.CanSendRemoteInput and not Recorder.Enabled,'Revocation not enforced');
    Input.SetPermission(False); Input.Capture; Input.PointerMove(0,0);
    Check(Length(Recorder.Events)=10,'Input after revocation');
    Client.Disconnect('input tests complete'); WaitState(Server,ssIdle); WaitState(Client,ssIdle);
    ServerFlow:=TAutomaticSessionFlow.Create; ClientFlow:=TAutomaticSessionFlow.Create;
    try
      Automatic:=True;
      for Cycle:=1 to 5 do begin
        EventDriven:=Cycle>2;LastClientState:=ssIdle;
        DenyNext:=Cycle=5;Denied:=False;
        ServerFlow.Reset; ClientFlow.Reset;
        Server.Listen(StrToInt(ParamStr(3)),Password);
        Client.Connect('127.0.0.1',StrToInt(ParamStr(3)));
        WaitState(Client,ssAwaitingPassword);
        Check(not Client.CanSendRemoteInput and not Recorder.Enabled,'Automatic input before password');
        Client.SupplyTemporaryPassword(Password);
        if Cycle=5 then begin
          Deadline:=GetTickCount64+15000;
          repeat Pump until (Denied and not Client.IsControlRequestPending) or
            (GetTickCount64>=Deadline);
          Check(Denied and not Client.CanSendRemoteInput and not Recorder.Enabled,
            'Denied automatic request enabled remote input');
          Deadline:=GetTickCount64+300;
          repeat Pump until GetTickCount64>=Deadline;
          Check(not Client.IsControlRequestPending and not Server.CanGrantControl,
            'Denied request was automatically repeated');
          Client.Disconnect('denial checked');WaitState(Server,ssIdle);WaitState(Client,ssIdle);
          Continue;
        end;
        Deadline:=GetTickCount64+15000;
        repeat Pump until Client.CanSendRemoteInput or (GetTickCount64>=Deadline);
        Check((Client.State=ssReady) and Client.CanSendRemoteInput and Recorder.Enabled,
          'Password did not automatically start remote control');
        Server.RevokeControl('test stop');
        Deadline:=GetTickCount64+300;
        repeat Pump until GetTickCount64>=Deadline;
        Check(not Client.CanSendRemoteInput and not Client.IsControlRequestPending and
          not Server.CanGrantControl,'Revocation automatically requested control again');
        Client.Disconnect('automatic flow complete'); WaitState(Server,ssIdle); WaitState(Client,ssIdle);
      end;
    finally ServerFlow.Free; ClientFlow.Free; end;
    WriteLn('PASS: shared event/poll admission and control, reconnect, no input before password or re-request after denial/revocation');
    AssistantWake.Free;ReceiverWake.Free;
    Input.Free; Sender.Free; Client.Free; Server.Free; CT.Free; ST.Free;
    Injector:=nil; Credential.Free; Crypto.Free;
    WriteLn('PASS: real QUIC/OPAQUE, separate control consent, denial/retry/grant, pointer/wheel/Unicode/HID sequence, focus releases and revocation');
  except on E: Exception do begin WriteLn(StdErr,E.Message); Halt(1); end; end;
end.
