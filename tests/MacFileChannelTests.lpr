program MacFileChannelTests;
{$mode objfpc}{$H+}{$interfaces corba}
uses cthreads, Interfaces, Forms, {$ifdef linux}GuiTransportPump,{$else}MacTransportPump,{$endif} SysUtils, Classes, LetsAssistCrypto, LetsAssistProtocol,
  LetsAssistSession, {$ifdef linux}LetsAssistPemCredential,LinuxDeviceIdentity,LetsAssistQueuedTransport;{$else}MacFileCredential, MacDeviceIdentity, MacSessionTransport;{$endif}
{$ifdef linux}
type TMacFileCredential=TPemFileCredential;TMacSessionTransport=TQueuedSessionTransport;TMacTransportPump=TGuiTransportPump;
{$endif}
type
  TReceiver = class
    Count: Integer;
    Bytes: QWord;
    OwnerThread: TThreadID;
    procedure Packet(const Text: UTF8String);
  end;
var Crypto:TOpaqueCryptoLibrary; Credential:TMacFileCredential;
  RT,TT:TMacSessionTransport; Receiver,Technician:TSessionController;
  RO,TO_:TReceiver; Deadline:QWord; Pass,I,Sent:Integer; Password,Body:string;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
procedure TReceiver.Packet(const Text:UTF8String);
begin
  Check(GetCurrentThreadID=OwnerThread,'File callback escaped owner thread');
  Check(Text=Body,'Dedicated stream changed bytes/order');
  Inc(Count); Inc(Bytes,Length(Text));
end;

var ReceiverWake, AssistantWake: TMacTransportPump;

procedure Pump;
begin Application.ProcessMessages;Sleep(1);end;
procedure WaitReady;
begin
  Deadline:=GetTickCount64+15000;
  repeat
    Pump;
    if Technician.AwaitingTemporaryPassword then Technician.SupplyTemporaryPassword(Password);
    if Receiver.CanGrantConsent then Receiver.GrantConsent;
  until ((Receiver.State=ssReady) and (Technician.State=ssReady)) or (GetTickCount64>Deadline);
  Check(Receiver.FilesNegotiated and Technician.FilesNegotiated,'File capability not negotiated');
end;
begin
  try
    Check(ParamCount=3,'Expected libraries, private fixture directory, port');
    Application.Initialize;
    Crypto:=TOpaqueCryptoLibrary.Create(ParamStr(1)+{$ifdef linux}'/libletsassist_crypto.so'{$else}'/libletsassist_crypto.dylib'{$endif});
    Credential:={$ifdef linux}EnsureLinuxDeviceIdentity{$else}EnsureMacDeviceIdentity{$endif}(ParamStr(2),Crypto);
    RT:=TMacSessionTransport.Create(nil,ParamStr(1)+{$ifdef linux}'/libmsquic.so'{$else}'/libmsquic.dylib'{$endif},Credential,True);
    TT:=TMacSessionTransport.Create(nil,ParamStr(1)+{$ifdef linux}'/libmsquic.so'{$else}'/libmsquic.dylib'{$endif},nil,True);

    ReceiverWake:=TMacTransportPump.Create(RT);AssistantWake:=TMacTransportPump.Create(TT);

    Receiver:=TSessionController.Create(RT,nil,'receiver',Crypto,nil,nil,nil,False,False,RT);
    Technician:=TSessionController.Create(TT,nil,'technician',Crypto,nil,nil,nil,False,False,TT);
    RO:=TReceiver.Create; TO_:=TReceiver.Create;
    RO.OwnerThread:=GetCurrentThreadID; TO_.OwnerThread:=GetCurrentThreadID;
    Receiver.OnFileMessage:=@RO.Packet; Technician.OnFileMessage:=@TO_.Packet;
    Body:='{"fixture":"'+StringOfChar('a',44000)+'"}';
    try
      Check(not Technician.SendFileMessage(Body),'Pre-auth file packet sent');
      for Pass:=1 to 2 do begin
        RO.Count:=0; TO_.Count:=0; RO.Bytes:=0; TO_.Bytes:=0;
        Password:=Crypto.GenerateTemporaryPassword;
        Receiver.Listen(StrToInt(ParamStr(3)),Password); Technician.Connect('127.0.0.1',StrToInt(ParamStr(3)));
        WaitReady;
        RT.SetFileForeground(True); TT.SetFileForeground(True);
        Sent:=0; Deadline:=GetTickCount64+30000;
        repeat
          for I:=1 to 32 do begin
            if (Sent=512) or not Technician.SendFileMessage(Body) then Break;
            Inc(Sent);
          end;
          Pump;
        until ((Sent=512) and (RO.Count=512)) or (GetTickCount64>Deadline);
        Check((Sent=512) and (RO.Count=512),'22 MB dedicated file stream stalled/lost packets');
        for I:=1 to 16 do Check(Receiver.SendFileMessage(Body),'Reverse file packet refused');
        Deadline:=GetTickCount64+10000;
        repeat Pump; until (TO_.Count=16) or (GetTickCount64>Deadline);
        Check(TO_.Count=16,'Reverse stream lost packets');
        RT.SetFileForeground(False); TT.SetFileForeground(False);
        Check(Technician.SendFileMessage(Body),'Pending packet refused');
        Sleep(100); // Native callback enqueues; owner has not dispatched it.
        RT.Stop; RT.Pump;
        Check(RO.Count=512,'Canceled connection dispatched stale file packet');
        TT.Stop; TT.Pump;
        Check(not Technician.SendFileMessage(Body),'Post-disconnect file packet sent');
      end;
      WriteLn('PASS dedicated QUIC files: OPAQUE, 22 MB, reverse stream, GUI thread, priority, queued cancellation and reconnect');
    finally
      AssistantWake.Free;ReceiverWake.Free;
      Technician.Free; Receiver.Free; TO_.Free; RO.Free;
      TT.Free; RT.Free; Credential.Free; Crypto.Free;
    end;
  except on E:Exception do begin WriteLn(StdErr,E.Message); Halt(1); end; end;
end.
