program MacSessionControllerTests;
{$mode objfpc}{$H+}
{$interfaces corba}
uses cthreads, SysUtils, BaseUnix, LetsAssistCrypto, LetsAssistProtocol,
  LetsAssistSession, LetsAssistTransportIntf,
  {$ifdef linux}LetsAssistPemCredential, LinuxDeviceIdentity, LetsAssistQueuedTransport;
  type TTestCredential = TPemFileCredential; TTestTransport = TQueuedSessionTransport;
  {$else}MacFileCredential, MacDeviceIdentity, MacSessionTransport;
  type TTestCredential = TMacFileCredential; TTestTransport = TMacSessionTransport;{$endif}
var Crypto: TOpaqueCryptoLibrary; Credential, Reloaded: TTestCredential;
    ServerTransport, ClientTransport: TTestTransport;
    Server, Client: TSessionController; Password, Fingerprint: string;
    Deadline: QWord; I: Integer; Info: Stat;
procedure Check(Condition: Boolean; const Detail: string);
begin if not Condition then raise Exception.Create(Detail); end;
procedure Pump;
begin
  ServerTransport.Pump;
  if Assigned(ClientTransport) then ClientTransport.Pump;
  Sleep(5);
end;
procedure WaitState(Session: TSessionController; Target: TSessionState);
var UntilTick: QWord;
begin
  UntilTick := GetTickCount64 + 15000;
  repeat
    Pump;
    if Session.State = Target then Exit;
  until GetTickCount64 >= UntilTick;
  raise Exception.Create('Timeout waiting for ' + SessionStateName(Target) + '; got ' + SessionStateName(Session.State));
end;
begin
  try
    Check(ParamCount >= 3, 'Expected library directory, private test data directory and port');
    Crypto := TOpaqueCryptoLibrary.Create(IncludeTrailingPathDelimiter(ParamStr(1)) + {$ifdef linux}'libletsassist_crypto.so'{$else}'libletsassist_crypto.dylib'{$endif});
    Credential := {$ifdef linux}EnsureLinuxDeviceIdentity{$else}EnsureMacDeviceIdentity{$endif}(ParamStr(2), Crypto);
    Fingerprint := Credential.Sha256Fingerprint;
    Reloaded := {$ifdef linux}EnsureLinuxDeviceIdentity{$else}EnsureMacDeviceIdentity{$endif}(ParamStr(2), Crypto);
    try Check(Reloaded.Sha256Fingerprint = Fingerprint, 'Identity changed on reload');
    finally Reloaded.Free; end;
    Check(fpStat(IncludeTrailingPathDelimiter(ParamStr(2))+'tls-identity/key.pem', Info) = 0, 'Key missing');
    Check((Info.st_mode and &777) = &600, 'Key is not private');
    ServerTransport := TTestTransport.Create(nil, IncludeTrailingPathDelimiter(ParamStr(1))+{$ifdef linux}'libmsquic.so'{$else}'libmsquic.dylib'{$endif}, Credential, True);
    Server := TSessionController.Create(ServerTransport, nil, 'Mac test receiver', Crypto,
      nil, nil, nil, False, False, nil, LETSASSIST_CAPABILITY_PROXY_STATUS);
    Password := Crypto.GenerateTemporaryPassword;
    if (ParamCount = 5) and (ParamStr(4) = '--connect') then begin
      Server.Connect('127.0.0.1', StrToInt(ParamStr(3)));
      WaitState(Server, ssAwaitingPassword);
      Server.SupplyTemporaryPassword(ParamStr(5));
      WaitState(Server, ssReady);
      WriteLn('READY'); Flush(Output);
      Deadline := GetTickCount64 + 60000;
      while (GetTickCount64 < Deadline) and (Server.State = ssReady) do Pump;
    end else if (ParamCount = 4) and (ParamStr(4) = '--serve') then begin
      Server.Listen(StrToInt(ParamStr(3)), Password);
      WriteLn('TEST_PASSWORD=', Password); Flush(Output);
      Deadline := GetTickCount64 + 180000;
      while GetTickCount64 < Deadline do begin
        Pump;
        if Server.CanGrantConsent then Server.GrantConsent;
        if Server.State = ssReady then begin
          WriteLn('READY'); Flush(Output);
          while (GetTickCount64 < Deadline) and (Server.State = ssReady) do Pump;
          Break;
        end;
      end;
    end else begin
      ClientTransport := TTestTransport.Create(nil, IncludeTrailingPathDelimiter(ParamStr(1))+{$ifdef linux}'libmsquic.so'{$else}'libmsquic.dylib'{$endif}, nil);
      Client := TSessionController.Create(ClientTransport, nil, 'Mac test assistant', Crypto,
        nil, nil, nil, False, False, nil, LETSASSIST_CAPABILITY_PROXY_STATUS);
      for I := 1 to 5 do begin
        Server.Listen(StrToInt(ParamStr(3)), Password);
        Client.Connect('127.0.0.1', StrToInt(ParamStr(3)));
        WaitState(Client, ssAwaitingPassword);
        Check(not Server.CanGrantConsent, 'Consent available before authentication');
        Client.SupplyTemporaryPassword(Password);
        WaitState(Server, ssAwaitingConsent);
        Deadline := GetTickCount64 + 15000;
        while not Server.CanGrantConsent and (GetTickCount64 < Deadline) do Pump;
        Check(Server.CanGrantConsent, 'Consent request did not arrive');
        Check(Client.State <> ssReady, 'Ready before local consent');
        Server.GrantConsent;
        WaitState(Client, ssReady);
        Check(Server.State = ssReady, 'Receiver not ready');
        Check(Server.LocalCapabilities = LETSASSIST_CAPABILITY_PROXY_STATUS, 'Receiver advertised missing backends');
        Check(Client.LocalCapabilities = LETSASSIST_CAPABILITY_PROXY_STATUS, 'Assistant advertised missing backends');
        Check(not Client.CanSendRemoteInput and not Server.CanStartVideoSend, 'Unavailable feature enabled');
        Client.Disconnect('test complete');
        WaitState(Server, ssIdle); WaitState(Client, ssIdle);
      end;
      { Explicit Cancel before processing queued connection events must win. }
      Server.Listen(StrToInt(ParamStr(3)), Password);
      Client.Connect('127.0.0.1', StrToInt(ParamStr(3)));
      ClientTransport.Stop; ClientTransport.Pump;
      Check(Client.State = ssIdle, 'Cancel left stale negotiation events');
      ServerTransport.Stop; ServerTransport.Pump;
      Check(Server.State = ssIdle, 'Stop listening did not reach Idle');
      Client.Free; Client := nil;
      ClientTransport.Free; ClientTransport := nil;
      WriteLn('PASS: persistent private identity, UI-thread session pump, limited capabilities, consent, reconnect and immediate cancel');
    end;
    Server.Free; ServerTransport.Free; Credential.Free; Crypto.Free;
  except on E: Exception do begin WriteLn(StdErr, E.ClassName, ': ', E.Message); Halt(1); end; end;
end.
