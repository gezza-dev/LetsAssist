program ProtocolTests;

{$mode objfpc}{$H+}

uses
  LetsAssistAuthContext,
  LetsAssistProtocol,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function Slice(const AData: TBytes; AOffset, ACount: SizeInt): TBytes;
begin
  Result := nil;
  SetLength(Result, ACount);
  if ACount > 0 then
    Move(AData[AOffset], Result[0], ACount);
end;

procedure TestRoundTrip;
var
  Decoder: TProtocolDecoder;
  Encoded: TBytes;
  Frame: TProtocolFrame;
begin
  Decoder := TProtocolDecoder.Create;
  try
    Encoded := EncodeTextMessage(mtHello, 'peer-one');
    Decoder.Append(Slice(Encoded, 0, 5));
    Check(not Decoder.TryReadFrame(Frame), 'Partial frame was decoded');
    Decoder.Append(Slice(Encoded, 5, Length(Encoded) - 5));
    Check(Decoder.TryReadFrame(Frame), 'Complete frame was not decoded');
    Check(Frame.MessageType = mtHello, 'Message type mismatch');
    Check(DecodeTextPayload(Frame) = 'peer-one', 'HELLO payload mismatch');
    Check(Decoder.BufferedByteCount = 0, 'Decoder retained bytes');
  finally
    Decoder.Free;
  end;
end;

procedure TestMultipleFrames;
var
  Combined: TBytes;
  Decoder: TProtocolDecoder;
  First: TBytes;
  Frame: TProtocolFrame;
  Second: TBytes;
begin
  First := EncodeProtocolVersion;
  Second := EncodeNonceMessage(mtPing, 123456789);
  SetLength(Combined, Length(First) + Length(Second));
  Move(First[0], Combined[0], Length(First));
  Move(Second[0], Combined[Length(First)], Length(Second));
  Decoder := TProtocolDecoder.Create;
  try
    Decoder.Append(Combined);
    Check(Decoder.TryReadFrame(Frame), 'First frame missing');
    Check(Frame.MessageType = mtProtocolVersion, 'First type mismatch');
    Check(Decoder.TryReadFrame(Frame), 'Second frame missing');
    Check(DecodeNonce(Frame) = 123456789, 'PING nonce mismatch');
    Check(not Decoder.TryReadFrame(Frame), 'Unexpected third frame');
  finally
    Decoder.Free;
  end;
end;

procedure TestInvalidMagic;
var
  Decoder: TProtocolDecoder;
  Encoded: TBytes;
  FailedAsExpected: Boolean;
  Frame: TProtocolFrame;
begin
  Encoded := EncodeTextMessage(mtHello, 'peer');
  Encoded[0] := 0;
  Decoder := TProtocolDecoder.Create;
  try
    Decoder.Append(Encoded);
    FailedAsExpected := False;
    try
      Decoder.TryReadFrame(Frame);
    except
      on EProtocolError do
        FailedAsExpected := True;
    end;
    Check(FailedAsExpected, 'Invalid magic was accepted');
  finally
    Decoder.Free;
  end;
end;

procedure TestAllMessages;
var
  Decoder: TProtocolDecoder;
  Encoded: TBytes;
  Frame: TProtocolFrame;
begin
  Decoder := TProtocolDecoder.Create;
  try
    Encoded := EncodeNonceMessage(mtPong, High(QWord));
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'PONG frame missing');
    Check(DecodeNonce(Frame) = High(QWord), 'PONG nonce mismatch');

    Encoded := EncodeTextMessage(mtDisconnect, 'test complete');
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'DISCONNECT frame missing');
    Check(DecodeTextPayload(Frame) = 'test complete',
      'DISCONNECT payload mismatch');

    SetLength(Encoded, LETSASSIST_AUTH_NONCE_SIZE);
    FillChar(Encoded[0], Length(Encoded), $A5);
    Encoded := EncodeAuthenticationMessage(mtAuthNonce, Encoded);
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'AUTH_NONCE frame missing');
    Check(Length(DecodeAuthenticationPayload(Frame)) =
      LETSASSIST_AUTH_NONCE_SIZE, 'AUTH_NONCE length mismatch');

    Encoded := EncodeAuthenticationMessage(mtOpaqueCredentialRequest,
      TBytes.Create(1, 2, 3));
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'OPAQUE request frame missing');
    Check(Frame.MessageType = mtOpaqueCredentialRequest,
      'OPAQUE request type mismatch');

    Encoded := EncodeAuthenticationMessage(mtAuthenticationSuccess, nil);
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'AUTHENTICATION_SUCCESS frame missing');
    Check(Length(DecodeAuthenticationPayload(Frame)) = 0,
      'AUTHENTICATION_SUCCESS payload is not empty');

    Encoded := EncodeConsentMessage(mtConsentRequest);
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'CONSENT_REQUEST frame missing');
    Check(DecodeConsentReason(Frame) = '',
      'CONSENT_REQUEST payload is not empty');

    Encoded := EncodeConsentMessage(mtConsentGranted);
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'CONSENT_GRANTED frame missing');
    Check(DecodeConsentReason(Frame) = '',
      'CONSENT_GRANTED payload is not empty');

    Encoded := EncodeConsentMessage(mtConsentDenied, 'test rejection');
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'CONSENT_DENIED frame missing');
    Check(DecodeConsentReason(Frame) = 'test rejection',
      'CONSENT_DENIED reason mismatch');

    Encoded := EncodeVideoControlMessage(mtVideoReceiveReady);
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'VIDEO_RECEIVE_READY frame missing');
    DecodeVideoControlMessage(Frame);

    Encoded := EncodeControlPermissionMessage(mtControlRequest);
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'CONTROL_REQUEST frame missing');
    Check(DecodeControlPermissionReason(Frame) = '',
      'CONTROL_REQUEST payload is not empty');

    Encoded := EncodeControlPermissionMessage(mtControlGranted);
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'CONTROL_GRANTED frame missing');
    Check(DecodeControlPermissionReason(Frame) = '',
      'CONTROL_GRANTED payload is not empty');

    Encoded := EncodeControlPermissionMessage(mtControlDenied, 'test denial');
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'CONTROL_DENIED frame missing');
    Check(DecodeControlPermissionReason(Frame) = 'test denial',
      'CONTROL_DENIED reason mismatch');

    Encoded := EncodeControlPermissionMessage(mtControlRevoked, 'test stop');
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'CONTROL_REVOKED frame missing');
    Check(DecodeControlPermissionReason(Frame) = 'test stop',
      'CONTROL_REVOKED reason mismatch');
  finally
    Decoder.Free;
  end;
end;

procedure TestCanonicalAuthenticationContext;
var
  AssistantContext: TBytes;
  AssistantNonce: TBytes;
  ReceiverContext: TBytes;
  ReceiverNonce: TBytes;
begin
  SetLength(ReceiverNonce, LETSASSIST_AUTH_NONCE_SIZE);
  SetLength(AssistantNonce, LETSASSIST_AUTH_NONCE_SIZE);
  FillChar(ReceiverNonce[0], Length(ReceiverNonce), $11);
  FillChar(AssistantNonce[0], Length(AssistantNonce), $22);
  ReceiverContext := BuildAuthenticationContext(arReceiver, 'receiver',
    'assistant', ReceiverNonce, AssistantNonce, LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH);
  AssistantContext := BuildAuthenticationContext(arAssistant, 'assistant',
    'receiver', AssistantNonce, ReceiverNonce, LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH);
  Check(Length(ReceiverContext) > 64, 'Authentication context is too short');
  Check(Length(ReceiverContext) = Length(AssistantContext),
    'Authentication contexts have different lengths');
  Check(CompareMem(@ReceiverContext[0], @AssistantContext[0],
    Length(ReceiverContext)), 'Authentication context is not canonical');
end;

begin
  try
    TestRoundTrip;
    TestMultipleFrames;
    TestInvalidMagic;
    TestAllMessages;
    TestCanonicalAuthenticationContext;
    WriteLn('LetsAssist protocol tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
