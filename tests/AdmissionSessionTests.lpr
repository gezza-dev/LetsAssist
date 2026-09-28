program AdmissionSessionTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistAdmissionSession, LetsAssistAdmission,
  LetsAssistCrypto, LetsAssistNetworkCredential, LetsAssistPublicRendezvousCodec;

procedure Check(Value: Boolean; const Detail: string);
begin
  if not Value then raise Exception.Create(Detail);
end;

procedure RunExchange(Crypto: TOpaqueCryptoLibrary; WrongPassword: Boolean);
var Assistant, Receiver: TAdmissionSession; Offer, Reply, Outgoing: UTF8String;
  Credential, Opened: TNetworkCredential; Password: string;
begin
  Assistant := TAdmissionSession.Create;
  Receiver := TAdmissionSession.Create;
  try
    Assistant.BeginAssistant(Crypto, 'assistant', 1000);
    Check(not Assistant.AnswerExpired(45999) and Assistant.AnswerExpired(46000),
      'Public answer deadline changed');
    Check(Receiver.OpenReceiver(Crypto, 'receiver', 'Nostr:fixture',
      'test1234', Offer), 'Receiver could not open');
    Check(Assistant.Accept(Offer, 'Nostr:fixture', Reply) = adsAwaitingPassword,
      'Offer did not request a password');
    Check(Assistant.Exchange.PeerName = 'receiver', 'Peer name lost');
    Check(not Assistant.AnswerExpired(1000000), 'Typing timed out the dial');
    Check(Length(Assistant.SessionKey) = 0, 'Key available before password');
    Password := 'test1234';
    if WrongPassword then Password := 'wrong123';
    Check(Assistant.SupplyPassword(Password, 1000000, Outgoing),
      'Could not supply password');
    Check(not Assistant.AuthenticationExpired(2000000),
      'Default Windows authentication acquired a new timeout');
    Receiver.Accept(Outgoing, 'Nostr:fixture', Reply);
    Assistant.Accept(Reply, 'Nostr:fixture', Outgoing);
    if WrongPassword then
    begin
      Check(Assistant.Exchange.Step = adsRefused, 'Wrong password accepted');
      Check(Length(Assistant.SessionKey) = 0, 'Refusal retained a usable key');
      Exit;
    end;
    Receiver.Accept(Outgoing, 'Nostr:fixture', Reply);
    Check(Assistant.Accept(Reply, 'Nostr:fixture', Outgoing) = adsGranted,
      'Correct password did not grant admission');
    { Windows destroys the protocol exchange now, before receiving the key. }
    Receiver.ReleaseExchange;
    Check(Receiver.Exchange = nil, 'Receiver exchange still alive');
    Credential := Default(TNetworkCredential);
    Credential.SetupKey := 'fixture-only-key';
    Credential.ManagementUrl := 'https://fixture.invalid';
    Outgoing := SealNetworkCredential(Crypto, Assistant.SessionKey,
      '123456789012', Credential);
    Opened := OpenNetworkCredential(Crypto, Receiver.SessionKey,
      '123456789012', Outgoing);
    Check(Opened.SetupKey = Credential.SetupKey,
      'Releasing the exchange lost the credential decryption key');
    Offer := SealPublicPayload(Crypto, Receiver.SessionKey,
      'overlay 100.64.0.2 45820');
    Assistant.ReleaseExchange;
    Check(OpenPublicPayload(Crypto, Assistant.SessionKey, Offer) =
      'overlay 100.64.0.2 45820', 'Late overlay offer could not be decrypted');
    { A new attempt must neither retain the previous key nor its binding. }
    Assistant.BeginAssistant(Crypto, 'assistant', 2000, DIAL_ANSWER_TIMEOUT_MS);
    Check(Length(Assistant.SessionKey) = 0, 'New attempt retained previous key');
    Check(not Assistant.AnswerExpired(21999) and Assistant.AnswerExpired(22000),
      'Private rendezvous deadline changed');
    Check(Receiver.OpenReceiver(Crypto, 'receiver', 'ntfy:next',
      'test1234', Offer), 'Second receiver attempt failed');
    Check(Length(Receiver.SessionKey) = 0, 'Receiver retained previous key');
    Check(Assistant.Accept(Offer, 'ntfy:next', Reply) = adsAwaitingPassword,
      'Previous binding contaminated the new attempt');
  finally
    Assistant.Free; Receiver.Free;
  end;
end;

procedure RunCancellation(Crypto: TOpaqueCryptoLibrary; AfterPassword: Boolean);
var Assistant, Receiver: TAdmissionSession; Offer, Reply, Outgoing: UTF8String;
  Refused: Boolean;
begin
  Assistant := TAdmissionSession.Create;
  Receiver := TAdmissionSession.Create;
  try
    Assistant.BeginAssistant(Crypto, 'assistant', 1000, 45000, 30000);
    Check(Receiver.OpenReceiver(Crypto, 'receiver', 'Nostr:cancel',
      'test1234', Offer), 'Receiver opening failed');
    Assistant.Accept(Offer, 'Nostr:cancel', Reply);
    if AfterPassword then
    begin
      Check(Assistant.SupplyPassword('test1234', 50000, Outgoing),
        'Supply password failed');
      Check(not Assistant.AuthenticationExpired(79999) and
        Assistant.AuthenticationExpired(80000), 'Explicit authentication deadline');
      Receiver.Accept(Outgoing, 'Nostr:cancel', Offer);
    end;
    Assistant.Reset;
    Assistant.Reset;
    Check(not Assistant.AnswerExpired(1000000) and
      not Assistant.AuthenticationExpired(1000000), 'Cancel left a timer');
    Check(not Assistant.SupplyPassword('test1234', 1000000, Reply),
      'Password accepted after cancel');
    Refused := False;
    try Assistant.Accept(Offer, 'Nostr:cancel', Reply);
    except on E: EAdmission do Refused := True; end;
    Check(Refused and (Length(Assistant.SessionKey) = 0),
      'Late offer/response revived a cancelled admission');
  finally
    Assistant.Free; Receiver.Free;
  end;
end;

procedure RunBindingAndForgedGrant(Crypto: TOpaqueCryptoLibrary);
var Assistant, Receiver: TAdmissionSession; Offer, Reply: UTF8String;
  Refused: Boolean;
begin
  Assistant := TAdmissionSession.Create;
  Receiver := TAdmissionSession.Create;
  try
    Assistant.BeginAssistant(Crypto, 'assistant', 1000);
    Check(Receiver.OpenReceiver(Crypto, 'receiver', 'Nostr:bound',
      'test1234', Offer), 'Receiver opening failed');
    Assistant.Accept(Offer, 'Nostr:bound', Reply);
    Refused := False;
    try Assistant.Accept('admit-ok', 'ntfy:wrong', Reply);
    except on E: EAdmission do Refused := True; end;
    Check(Refused, 'Binding change accepted');
    Check(Assistant.Accept('admit-ok', 'Nostr:bound', Reply) = adsFailed,
      'Forged grant accepted');
    Check(Length(Assistant.SessionKey) = 0, 'Forged grant produced a key');
    Assistant.Reset;
    Check(not Assistant.SupplyPassword('test1234', 0, Reply),
      'Reset did not invalidate admission');
  finally
    Assistant.Free; Receiver.Free;
  end;
end;

var Crypto: TOpaqueCryptoLibrary; LibraryName: string;
begin
  Crypto := nil;
  try
    try
      LibraryName := ParamStr(1);
      if LibraryName = '' then
        LibraryName := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
          'letsassist_crypto.dll';
      Crypto := TOpaqueCryptoLibrary.Create(LibraryName);
      RunExchange(Crypto, False);
      WriteLn('PASS shared admission: password, retained credential/overlay key, fresh attempt');
      RunExchange(Crypto, True);
      WriteLn('PASS shared admission: refusal exposes no session key');
      RunCancellation(Crypto, False);
      RunCancellation(Crypto, True);
      WriteLn('PASS shared admission: deadlines, cancellation and late envelopes');
      RunBindingAndForgedGrant(Crypto);
      WriteLn('PASS shared admission: binding and forged grant rejected');
    except on E: Exception do begin WriteLn(StdErr, E.Message); ExitCode := 1; end; end;
  finally Crypto.Free; end;
end.
