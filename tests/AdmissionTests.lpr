program AdmissionTests;

{$mode objfpc}{$H+}

{ The password, proved before anything is given away.

  What this has to establish is not only that the right password succeeds. It
  is that a wrong one fails, that the two peers end up holding the same key
  and that nobody else could, and that an envelope arriving out of turn is
  refused rather than quietly folded into the transcript. The last one matters
  most: this exchange runs over a relay that anyone can talk to once they know
  nine digits. }

uses
  LetsAssistAdmission,
  LetsAssistCrypto,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function Same(const A, B: TBytes): Boolean;
var
  Index: Integer;
begin
  Result := (Length(A) > 0) and (Length(A) = Length(B));
  if not Result then
    Exit;
  for Index := 0 to High(A) do
    if A[Index] <> B[Index] then
      Exit(False);
end;

{ One complete exchange, driven envelope by envelope the way the two machines
  will drive it over the relay. }
procedure RunExchange(ACrypto: TOpaqueCryptoLibrary;
  const AReceiverPassword, AAssistantPassword: string;
  out AReceiverStep, AAssistantStep: TAdmissionStep;
  out AKeysMatch: Boolean; out AKey: TBytes;
  const ReceiverBinding: string = ''; const AssistantBinding: string = '');
var
  Assistant: TAdmissionExchange;
  Envelope: UTF8String;
  Receiver: TAdmissionExchange;
  Reply: UTF8String;
begin
  AKeysMatch := False;
  AKey := nil;
  Assistant := nil;
  Receiver := TAdmissionExchange.Create(ACrypto, adReceiver, 'assistito');
  try
    Assistant := TAdmissionExchange.Create(ACrypto, adAssistant, 'tecnico');
    Receiver.BindTransport(ReceiverBinding);Assistant.BindTransport(AssistantBinding);

    Check(Receiver.Open(AReceiverPassword, Envelope),
      'The assisted machine would not open the admission');
    Check(Assistant.Accept(Envelope, Reply) = adsAwaitingPassword,
      'The assistant did not ask for a password after the offer');
    Check(Reply = '', 'The assistant answered the offer before being told ' +
      'the password');
    Check(Assistant.PeerName = 'assistito',
      'The assistant did not learn who it was talking to');

    Check(Assistant.SupplyPassword(AAssistantPassword, Envelope),
      'The assistant would not start the key exchange');
    Receiver.Accept(Envelope, Reply);
    if Receiver.Step in [adsRefused, adsFailed] then
    begin
      AReceiverStep := Receiver.Step;
      AAssistantStep := Assistant.Step;
      Exit;
    end;

    Assistant.Accept(Reply, Envelope);
    if Assistant.Step in [adsRefused, adsFailed] then
    begin
      { A wrong password fails here, on the assistant, before anything is
        sent back. }
      AAssistantStep := Assistant.Step;
      AReceiverStep := Receiver.Step;
      Exit;
    end;

    Receiver.Accept(Envelope, Reply);
    Assistant.Accept(Reply, Envelope);

    AReceiverStep := Receiver.Step;
    AAssistantStep := Assistant.Step;
    if (AReceiverStep = adsGranted) and (AAssistantStep = adsGranted) then
    begin
      AKeysMatch := Same(Receiver.SessionKey, Assistant.SessionKey);
      AKey := Receiver.SessionKey;
    end;
  finally
    Assistant.Free;
    Receiver.Free;
  end;
end;

procedure CheckOutOfOrderRefused(ACrypto: TOpaqueCryptoLibrary);
var
  Receiver: TAdmissionExchange;
  Envelope: UTF8String;
  Reply: UTF8String;
begin
  Receiver := TAdmissionExchange.Create(ACrypto, adReceiver, 'assistito');
  try
    Check(Receiver.Open('a1b2c3d4', Envelope), 'The admission did not open');
    { The proof, without the request that has to come before it. Accepting
      this would mean finishing a key exchange that never started. }
    Check(Receiver.Accept('admit-proof AAAA', Reply) = adsFailed,
      'A proof was accepted before the request that precedes it');
  finally
    Receiver.Free;
  end;

  Receiver := TAdmissionExchange.Create(ACrypto, adReceiver, 'assistito');
  try
    Check(Receiver.Open('a1b2c3d4', Envelope), 'The admission did not open');
    Check(Receiver.Accept('admit-request 0.3.1 not-base64', Reply) = adsFailed,
      'A malformed request was not refused');
  finally
    Receiver.Free;
  end;
end;

{ The assistant must not be able to claim admission on its own say-so: an
  "admit-ok" that arrives without a key exchange behind it decides nothing. }
procedure CheckForgedGrantRefused(ACrypto: TOpaqueCryptoLibrary);
var
  Assistant: TAdmissionExchange;
  Reply: UTF8String;
begin
  Assistant := TAdmissionExchange.Create(ACrypto, adAssistant, 'tecnico');
  try
    Check(Assistant.Accept('admit-ok', Reply) = adsFailed,
      'An unearned grant was accepted');
  finally
    Assistant.Free;
  end;
end;

var
  AssistantStep: TAdmissionStep;
  Crypto: TOpaqueCryptoLibrary;
  FirstKey: TBytes;
  KeysMatch: Boolean;
  LibraryName: string;
  ReceiverStep: TAdmissionStep;
  SecondKey: TBytes;
  SecondKeysMatch: Boolean;
begin
  Crypto := nil;
  try
    LibraryName := ParamStr(1);
    if LibraryName = '' then
      LibraryName := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
        'letsassist_crypto.dll';
    Crypto := TOpaqueCryptoLibrary.Create(LibraryName);

    RunExchange(Crypto, 'a1b2c3d4', 'a1b2c3d4', ReceiverStep, AssistantStep,
      KeysMatch, FirstKey);
    Check(ReceiverStep = adsGranted,
      'The assisted machine did not admit the right password');
    Check(AssistantStep = adsGranted,
      'The assistant was not told it had been admitted');
    Check(KeysMatch, 'The two peers did not agree on a key');
    WriteLn('Admission with the right password: OK');

    { Every exchange must produce its own key. The same password twice must
      not give the same key twice, or whatever is later encrypted under it
      would repeat across sessions - and the nonces are there precisely so it
      does not. }
    RunExchange(Crypto, 'a1b2c3d4', 'a1b2c3d4', ReceiverStep, AssistantStep,
      SecondKeysMatch, SecondKey);
    Check(SecondKeysMatch, 'A second exchange did not agree on a key');
    Check(not Same(FirstKey, SecondKey),
      'Two exchanges with the same password produced the same key');
    WriteLn('Admission twice over, with a key of its own each time: OK');

    RunExchange(Crypto, 'a1b2c3d4', 'z9y8x7w6', ReceiverStep, AssistantStep,
      KeysMatch, SecondKey);
    Check(AssistantStep = adsRefused,
      'A wrong password was not refused');
    Check(not KeysMatch, 'A wrong password still produced a shared key');
    WriteLn('Admission with the wrong password: refused');

    RunExchange(Crypto, 'a1b2c3d4', 'a1b2c3d4', ReceiverStep, AssistantStep,
      KeysMatch, SecondKey, 'Nostr:attempt:keys', 'Nostr:attempt:keys');
    Check(KeysMatch and (AssistantStep=adsGranted),'Matching transport binding failed');
    RunExchange(Crypto, 'a1b2c3d4', 'a1b2c3d4', ReceiverStep, AssistantStep,
      KeysMatch, SecondKey, 'Nostr:attempt:keys', 'ntfy:attempt:keys');
    Check(not KeysMatch and (AssistantStep<>adsGranted),'Cross-backend binding accepted');
    WriteLn('Admission bound to the same backend, attempt and identities: OK');
    CheckOutOfOrderRefused(Crypto);
    WriteLn('Admission envelopes out of turn: refused');

    CheckForgedGrantRefused(Crypto);
    WriteLn('Admission claimed without a key exchange: refused');

    WriteLn('LetsAssist admission tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
  Crypto.Free;
end.
