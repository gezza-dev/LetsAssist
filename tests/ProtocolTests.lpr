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
  FailedAsExpected: Boolean;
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

    Encoded := EncodeVideoControlMessage(mtVideoKeyFrameRequest);
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame),
      'VIDEO_KEYFRAME_REQUEST frame missing');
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

    Encoded := EncodeClipboardText('line one'#13#10'line two');
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'CLIPBOARD_TEXT frame missing');
    Check(DecodeClipboardText(Frame) = 'line one'#13#10'line two',
      'CLIPBOARD_TEXT payload mismatch');

    Encoded := EncodeSessionCapabilities(LETSASSIST_KNOWN_CAPABILITIES or
      (QWord(1) shl 63));
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'SESSION_CAPABILITIES frame missing');
    Check(DecodeSessionCapabilities(Frame) =
      (LETSASSIST_KNOWN_CAPABILITIES or (QWord(1) shl 63)),
      'SESSION_CAPABILITIES payload mismatch');
    Check(Pos('unknown=0x', SessionCapabilitiesDescription(
      DecodeSessionCapabilities(Frame))) > 0,
      'Unknown capability was not preserved for diagnostics');

    Encoded := EncodeFrame(mtSessionCapabilities, TBytes.Create($01));
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame),
      'Malformed SESSION_CAPABILITIES frame missing');
    FailedAsExpected := False;
    try
      DecodeSessionCapabilities(Frame);
    except
      on EProtocolError do FailedAsExpected := True;
    end;
    Check(FailedAsExpected,
      'Malformed SESSION_CAPABILITIES payload was accepted');
  finally
    Decoder.Free;
  end;
end;

procedure TestClipboardValidation;
var
  FailedAsExpected: Boolean;
  InvalidText: UTF8String;
  OversizedText: UTF8String;
begin
  Check(Length(EncodeClipboardText('')) = LETSASSIST_FRAME_HEADER_SIZE,
    'Empty clipboard text was not encoded');

  SetLength(InvalidText, 2);
  InvalidText[1] := AnsiChar($C0);
  InvalidText[2] := AnsiChar($AF);
  FailedAsExpected := False;
  try
    EncodeClipboardText(InvalidText);
  except
    on EProtocolError do FailedAsExpected := True;
  end;
  Check(FailedAsExpected, 'Malformed UTF-8 clipboard text was accepted');

  SetLength(OversizedText, LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE);
  FillChar(OversizedText[1], Length(OversizedText), Ord('A'));
  Check(Length(EncodeClipboardText(OversizedText)) =
    LETSASSIST_FRAME_HEADER_SIZE + LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE,
    'Maximum-size clipboard text was rejected');

  SetLength(OversizedText, LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE + 1);
  FillChar(OversizedText[1], Length(OversizedText), Ord('A'));
  FailedAsExpected := False;
  try
    EncodeClipboardText(OversizedText);
  except
    on EProtocolError do FailedAsExpected := True;
  end;
  Check(FailedAsExpected, 'Oversized clipboard text was accepted');
end;

procedure TestCanonicalAuthenticationContext;
var
  AssistantContext: TBytes;
  AssistantNonce: TBytes;
  CertificateFingerprint: TBytes;
  ReceiverContext: TBytes;
  ReceiverNonce: TBytes;
begin
  SetLength(ReceiverNonce, LETSASSIST_AUTH_NONCE_SIZE);
  SetLength(AssistantNonce, LETSASSIST_AUTH_NONCE_SIZE);
  FillChar(ReceiverNonce[0], Length(ReceiverNonce), $11);
  FillChar(AssistantNonce[0], Length(AssistantNonce), $22);
  SetLength(CertificateFingerprint,
    LETSASSIST_AUTH_CHANNEL_BINDING_SIZE);
  FillChar(CertificateFingerprint[0], Length(CertificateFingerprint), $33);
  ReceiverContext := BuildAuthenticationContext(arReceiver, 'receiver',
    'assistant', ReceiverNonce, AssistantNonce, CertificateFingerprint,
    LETSASSIST_CAPABILITY_SCREEN_CAPTURE or
    LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE or
    LETSASSIST_CAPABILITY_CLIPBOARD_TEXT,
    LETSASSIST_CAPABILITY_SCREEN_VIEW or
    LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND or
    LETSASSIST_CAPABILITY_CLIPBOARD_TEXT,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR,
    LETSASSIST_PROTOCOL_PATCH);
  AssistantContext := BuildAuthenticationContext(arAssistant, 'assistant',
    'receiver', AssistantNonce, ReceiverNonce, CertificateFingerprint,
    LETSASSIST_CAPABILITY_SCREEN_VIEW or
    LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND or
    LETSASSIST_CAPABILITY_CLIPBOARD_TEXT,
    LETSASSIST_CAPABILITY_SCREEN_CAPTURE or
    LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE or
    LETSASSIST_CAPABILITY_CLIPBOARD_TEXT,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR,
    LETSASSIST_PROTOCOL_PATCH);
  Check(Length(ReceiverContext) > 64, 'Authentication context is too short');
  Check(Length(ReceiverContext) = Length(AssistantContext),
    'Authentication contexts have different lengths');
  Check(CompareMem(@ReceiverContext[0], @AssistantContext[0],
    Length(ReceiverContext)), 'Authentication context is not canonical');
end;

procedure TestCertificateChannelBinding;
var
  BindingA: TBytes;
  BindingB: TBytes;
  ContextA: TBytes;
  ContextB: TBytes;
  LocalNonce: TBytes;
  PeerNonce: TBytes;
begin
  SetLength(BindingA, LETSASSIST_AUTH_CHANNEL_BINDING_SIZE);
  SetLength(BindingB, LETSASSIST_AUTH_CHANNEL_BINDING_SIZE);
  FillChar(BindingA[0], Length(BindingA), $AA);
  FillChar(BindingB[0], Length(BindingB), $BB);
  SetLength(LocalNonce, LETSASSIST_AUTH_CONTEXT_NONCE_SIZE);
  SetLength(PeerNonce, LETSASSIST_AUTH_CONTEXT_NONCE_SIZE);
  FillChar(LocalNonce[0], Length(LocalNonce), $11);
  FillChar(PeerNonce[0], Length(PeerNonce), $22);
  ContextA := BuildAuthenticationContext(arReceiver, 'receiver', 'assistant',
    LocalNonce, PeerNonce, BindingA, LETSASSIST_KNOWN_CAPABILITIES,
    LETSASSIST_KNOWN_CAPABILITIES, LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH);
  ContextB := BuildAuthenticationContext(arReceiver, 'receiver', 'assistant',
    LocalNonce, PeerNonce, BindingB, LETSASSIST_KNOWN_CAPABILITIES,
    LETSASSIST_KNOWN_CAPABILITIES, LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH);
  Check(not CompareMem(@ContextA[0], @ContextB[0], Length(ContextA)),
    'Certificate fingerprint did not change the authentication transcript');
end;

procedure TestCapabilityAuthenticationBinding;
var
  Binding: TBytes;
  ContextA: TBytes;
  ContextB: TBytes;
  LocalNonce: TBytes;
  PeerNonce: TBytes;
begin
  SetLength(Binding, LETSASSIST_AUTH_CHANNEL_BINDING_SIZE);
  FillChar(Binding[0], Length(Binding), $AA);
  SetLength(LocalNonce, LETSASSIST_AUTH_CONTEXT_NONCE_SIZE);
  SetLength(PeerNonce, LETSASSIST_AUTH_CONTEXT_NONCE_SIZE);
  FillChar(LocalNonce[0], Length(LocalNonce), $11);
  FillChar(PeerNonce[0], Length(PeerNonce), $22);
  ContextA := BuildAuthenticationContext(arReceiver, 'receiver', 'assistant',
    LocalNonce, PeerNonce, Binding, LETSASSIST_KNOWN_CAPABILITIES,
    LETSASSIST_KNOWN_CAPABILITIES, LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH);
  ContextB := BuildAuthenticationContext(arReceiver, 'receiver', 'assistant',
    LocalNonce, PeerNonce, Binding, LETSASSIST_KNOWN_CAPABILITIES,
    LETSASSIST_KNOWN_CAPABILITIES xor
    LETSASSIST_CAPABILITY_CLIPBOARD_TEXT, LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH);
  Check(not CompareMem(@ContextA[0], @ContextB[0], Length(ContextA)),
    'Capabilities did not change the authentication transcript');
end;

begin
  try
    TestRoundTrip;
    TestMultipleFrames;
    TestInvalidMagic;
    TestAllMessages;
    TestClipboardValidation;
    TestCanonicalAuthenticationContext;
    TestCertificateChannelBinding;
    TestCapabilityAuthenticationBinding;
    WriteLn('LetsAssist protocol tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
