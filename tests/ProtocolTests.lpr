program ProtocolTests;

{$mode objfpc}{$H+}

uses
  LetsAssistAuthContext,
  LetsAssistProtocol,
  LetsAssistVersion,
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
  Activity, DecodedActivity: TVideoSenderActivity;
  InvalidIndex: Integer;
  Decoder: TProtocolDecoder;
  Feedback: TVideoReceiverFeedback;
  DecodedFeedback: TVideoReceiverFeedback;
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

    Activity := Default(TVideoSenderActivity);
    Activity.Idle := True;
    Activity.LastFrameTimestampMilliseconds := High(QWord);
    Decoder.Append(EncodeVideoSenderActivity(Activity));
    Check(Decoder.TryReadFrame(Frame), 'Sender activity frame missing');
    DecodedActivity := DecodeVideoSenderActivity(Frame);
    Check(DecodedActivity.Idle and
      (DecodedActivity.LastFrameTimestampMilliseconds = High(QWord)),
      'Sender activity timestamp/flag did not round trip');
    for InvalidIndex := 0 to 3 do
    begin
      Frame.MessageType := mtVideoSenderActivity;
      Frame.Payload := TBytes.Create(1, 0, 0, 0, 0, 0, 0, 0, 1);
      case InvalidIndex of
        0: SetLength(Frame.Payload, 8);
        1: Frame.Payload[0] := 2;
        2: Frame.Payload[8] := 0;
        3: Frame.MessageType := mtPing;
      end;
      FailedAsExpected := False;
      try
        DecodeVideoSenderActivity(Frame);
      except
        on EProtocolError do FailedAsExpected := True;
      end;
      Check(FailedAsExpected, 'Malformed sender activity accepted');
    end;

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

    Feedback := Default(TVideoReceiverFeedback);
    Feedback.DisplayQueueMilliseconds := 125;
    Feedback.DecodedFramesPerSecondTenths := 96;
    Feedback.DisplayedFramesPerSecondTenths := 88;
    Feedback.StaleFramesReplacedSinceLastReport := 2;
    Feedback.CpuPercentTenths := 431;
    Encoded := EncodeVideoReceiverFeedback(Feedback);
    Decoder.Append(Encoded);
    Check(Decoder.TryReadFrame(Frame), 'VIDEO_RECEIVER_FEEDBACK frame missing');
    DecodedFeedback := DecodeVideoReceiverFeedback(Frame);
    Check((DecodedFeedback.DisplayQueueMilliseconds = 125) and
      (DecodedFeedback.DecodedFramesPerSecondTenths = 96) and
      (DecodedFeedback.DisplayedFramesPerSecondTenths = 88) and
      (DecodedFeedback.StaleFramesReplacedSinceLastReport = 2) and
      (DecodedFeedback.CpuPercentTenths = 431),
      'VIDEO_RECEIVER_FEEDBACK payload mismatch');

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

{ The log batch a session carries from the assisted machine. Checked the same
  way clipboard text is, and for the same reason: it arrives from the other
  machine, and a diagnostic channel that accepted anything would be a way to
  move anything. }
procedure TestLogLinesValidation;
var
  Decoder: TProtocolDecoder;
  FailedAsExpected: Boolean;
  Frame: TProtocolFrame;
  Batch: UTF8String;
  Malformed: UTF8String;
begin
  Batch := '2026-09-02 18:42:47.705 [INFO] first' + #10 +
    '2026-09-02 18:42:48.482 [WARN] second';
  Decoder := TProtocolDecoder.Create;
  try
    Decoder.Append(EncodeLogLines(Batch));
    Check(Decoder.TryReadFrame(Frame), 'A log batch did not decode');
    Check(Frame.MessageType = mtLogLines, 'A log batch decoded as ' +
      MessageTypeName(Frame.MessageType));
    Check(DecodeLogLines(Frame) = Batch,
      'A log batch did not survive the round trip');
  finally
    Decoder.Free;
  end;

  Check(MessageTypeName(mtLogLines) = 'LOG_LINES',
    'The log message has no name');

  FailedAsExpected := False;
  try
    EncodeLogLines(UTF8String(StringOfChar('x',
      LETSASSIST_MAX_LOG_BATCH_SIZE + 1)));
  except
    on E: EProtocolError do
      FailedAsExpected := True;
  end;
  Check(FailedAsExpected, 'An oversized log batch was accepted');

  { Built byte by byte and never from a character constant. Written as
    UTF8String(#$C3), a lone lead byte is converted from the system code page
    into valid UTF-8 before the check ever sees it, and the test would pass
    while proving nothing - which is exactly what it did. }
  SetLength(Malformed, 2);
  Malformed[1] := AnsiChar($C0);
  Malformed[2] := AnsiChar($AF);
  FailedAsExpected := False;
  try
    EncodeLogLines(Malformed);
  except
    on E: EProtocolError do
      FailedAsExpected := True;
  end;
  Check(FailedAsExpected, 'A malformed log batch was accepted');

  { And the refusal names which message was wrong, not merely that one was:
    clipboard text and a log batch share the walk and must not share the
    complaint. }
  try
    EncodeLogLines(Malformed);
  except
    on E: EProtocolError do
      Check(Pos('Log batch', E.Message) > 0,
        'A malformed log batch was reported as: ' + E.Message);
  end;
  try
    EncodeClipboardText(Malformed);
  except
    on E: EProtocolError do
      Check(Pos('Clipboard text', E.Message) > 0,
        'Malformed clipboard text was reported as: ' + E.Message);
  end;
  WriteLn('Log batch framing and refusals: OK');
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
    LETSASSIST_PROTOCOL_PATCH,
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
    LETSASSIST_PROTOCOL_PATCH,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR,
    LETSASSIST_PROTOCOL_PATCH);
  Check(Length(ReceiverContext) > 64, 'Authentication context is too short');
  Check(Length(ReceiverContext) = Length(AssistantContext),
    'Authentication contexts have different lengths');
  Check(CompareMem(@ReceiverContext[0], @AssistantContext[0],
    Length(ReceiverContext)), 'Authentication context is not canonical');
end;

{ Without this, no message could ever be added to the protocol: an older peer
  would tear the connection down the first time a newer one used it. }
{ The core must not be bound to a single codec: peers agree on one instead of
  assuming it, so a future build can add a codec without breaking older peers. }
procedure TestVideoCodecNegotiation;
var
  Base: TSessionCapabilities;
begin
  Base := LETSASSIST_CAPABILITY_SCREEN_CAPTURE or
    LETSASSIST_CAPABILITY_SCREEN_VIEW;
  Check(NegotiateVideoCodec(Base or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264,
    Base or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264) = nvcH264,
    'Two H.264 peers did not agree on H.264');
  { A peer that also offers a denser codec still falls back to the one the
    other side actually has. }
  Check(NegotiateVideoCodec(Base or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or
    LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC,
    Base or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264) = nvcH264,
    'A newer peer did not fall back to the codec both sides share');
  { When both offer it, the denser codec wins, because the constrained side is
    normally the assisted peer uplink. }
  Check(NegotiateVideoCodec(Base or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or
    LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC,
    Base or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or
    LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC) = nvcHevc,
    'Two HEVC-capable peers did not prefer HEVC');
  { No shared codec must be reported as such rather than silently assumed. }
  Check(NegotiateVideoCodec(Base or LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC,
    Base or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264) = nvcNone,
    'Peers with no codec in common still agreed on one');
  Check(NegotiateVideoCodec(Base, Base) = nvcNone,
    'Peers advertising no codec at all still agreed on one');
  { The reserved bits must stay inside the known set, or a peer advertising
    them would be reported as using unknown capabilities. }
  Check((LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 and
    LETSASSIST_KNOWN_CAPABILITIES) <> 0,
    'The H.264 capability is outside the known set');
  Check((LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC and
    LETSASSIST_KNOWN_CAPABILITIES) <> 0,
    'The reserved HEVC capability is outside the known set');
end;

procedure TestUnknownMessageTypesAreSkipped;
var
  Decoder: TProtocolDecoder;
  Frame: TProtocolFrame;
  Payload: TBytes;
  Stream: TBytes;
  Unknown: TBytes;

  function BuildUnknownFrame(AMessageType: Word;
    APayloadLength: Integer): TBytes;
  var
    Index: Integer;
  begin
    Result := nil;
    SetLength(Result, LETSASSIST_FRAME_HEADER_SIZE + APayloadLength);
    Result[0] := $4C;
    Result[1] := $41;
    Result[2] := $53;
    Result[3] := $31;
    Result[4] := LETSASSIST_PROTOCOL_MAJOR;
    Result[5] := LETSASSIST_PROTOCOL_MINOR;
    Result[6] := Byte(AMessageType shr 8);
    Result[7] := Byte(AMessageType);
    Result[8] := Byte(APayloadLength shr 24);
    Result[9] := Byte(APayloadLength shr 16);
    Result[10] := Byte(APayloadLength shr 8);
    Result[11] := Byte(APayloadLength);
    for Index := 0 to APayloadLength - 1 do
      Result[LETSASSIST_FRAME_HEADER_SIZE + Index] := Byte(Index);
  end;

  procedure AppendStream(const AData: TBytes);
  var
    Offset: SizeInt;
  begin
    Offset := Length(Stream);
    SetLength(Stream, Offset + Length(AData));
    if Length(AData) > 0 then
      Move(AData[0], Stream[Offset], Length(AData));
  end;

begin
  Decoder := TProtocolDecoder.Create;
  Stream := nil;
  try
    { An unknown frame with a non-empty payload sits between two known ones.
      The known frames must both survive, which only holds if the declared
      length is used to step over the unknown one exactly. }
    Unknown := BuildUnknownFrame(9000, 37);
    AppendStream(EncodeTextMessage(mtHello, 'first'));
    AppendStream(Unknown);
    AppendStream(EncodeTextMessage(mtHello, 'second'));
    Decoder.Append(Stream);

    Check(Decoder.TryReadFrame(Frame), 'The first known frame was lost');
    Check(Frame.MessageType = mtHello, 'The first frame changed type');
    Check(DecodeTextPayload(Frame) = 'first',
      'The first frame payload is wrong');

    Check(Decoder.TryReadFrame(Frame),
      'The frame after an unknown one was lost');
    Check(Frame.MessageType = mtHello, 'The second frame changed type');
    Check(DecodeTextPayload(Frame) = 'second',
      'Stream synchronisation was lost across an unknown frame');

    Check(not Decoder.TryReadFrame(Frame), 'The decoder produced extra frames');
    Check(Decoder.SkippedFrameCount = 1,
      'The skipped frame was not counted');
    Check(Decoder.LastSkippedMessageType = 9000,
      'The skipped message type was not recorded');

    { An oversized declared length is still fatal: skipping relies on the
      length, so it cannot be trusted beyond the bound. }
    Decoder.Clear;
    Check(Decoder.SkippedFrameCount = 0,
      'Clear did not reset the skipped-frame count');
    Payload := BuildUnknownFrame(9001, 0);
    Payload[8] := $FF;
    Payload[9] := $FF;
    Payload[10] := $FF;
    Payload[11] := $FF;
    Decoder.Append(Payload);
    try
      Decoder.TryReadFrame(Frame);
      Check(False, 'An oversized unknown frame was accepted');
    except
      on E: EProtocolError do
        ;
    end;
  finally
    Decoder.Free;
  end;
end;

{ The build number is written twice in one unit - once as three numbers, which
  become the protocol version on the wire, and once as text, which becomes the
  ALPN and the window title - and the two have drifted before. They drifted
  again in 0.3.144, which announced itself to its peer as 0.3.143 while
  agreeing an ALPN of 0.3.144: harmless in itself, and misleading in exactly
  the place a mismatched pair of machines is diagnosed from. }
procedure TestVersionTextMatchesTheNumbers;
begin
  Check(LETSASSIST_VERSION = Format('%d.%d.%d', [LETSASSIST_VERSION_MAJOR,
    LETSASSIST_VERSION_MINOR, LETSASSIST_VERSION_PATCH]),
    Format('The version text is %s and the numbers say %d.%d.%d',
    [LETSASSIST_VERSION, LETSASSIST_VERSION_MAJOR, LETSASSIST_VERSION_MINOR,
    LETSASSIST_VERSION_PATCH]));
  WriteLn('Version text and version numbers agree: OK');
end;

procedure TestVersionCompatibilityRange;
var
  Version: TProtocolVersion;
begin
  Version.Major := LETSASSIST_PROTOCOL_MAJOR;
  Version.Minor := LETSASSIST_PROTOCOL_MINOR;
  Version.Patch := LETSASSIST_PROTOCOL_PATCH;
  Check(IsCompatibleProtocolVersion(Version),
    'This build rejected its own version');
  { The patch must never gate compatibility: peers update independently once
    the software is distributed. }
  Version.Patch := 0;
  Check(IsCompatibleProtocolVersion(Version),
    'An older patch was rejected');
  Version.Patch := 255;
  Check(IsCompatibleProtocolVersion(Version),
    'A newer patch was rejected');
  { A newer minor is accepted; it is responsible for speaking a subset this
    build understands. }
  Version.Minor := LETSASSIST_PROTOCOL_MINOR + 1;
  Check(IsCompatibleProtocolVersion(Version),
    'A newer minor was rejected');
  { Below the supported minor, and across a major, compatibility ends. }
  Version.Minor := LETSASSIST_PROTOCOL_MINIMUM_MINOR - 1;
  Check(not IsCompatibleProtocolVersion(Version),
    'A minor below the supported range was accepted');
  Version.Minor := LETSASSIST_PROTOCOL_MINOR;
  Version.Major := LETSASSIST_PROTOCOL_MAJOR + 1;
  Check(not IsCompatibleProtocolVersion(Version),
    'A different major was accepted');
end;

{ Once versions may differ, each peer binding only its own build would produce
  two different transcripts and fail authentication instead of the version
  check. Both versions must be bound, and both peers must derive the same
  bytes. }
procedure TestBothPeerVersionsBindAuthentication;
var
  AssistantContext: TBytes;
  Binding: TBytes;
  BaselineContext: TBytes;
  ReceiverContext: TBytes;
  ReceiverNonce: TBytes;
  AssistantNonce: TBytes;
begin
  SetLength(Binding, LETSASSIST_AUTH_CHANNEL_BINDING_SIZE);
  FillChar(Binding[0], Length(Binding), $CC);
  SetLength(ReceiverNonce, LETSASSIST_AUTH_CONTEXT_NONCE_SIZE);
  SetLength(AssistantNonce, LETSASSIST_AUTH_CONTEXT_NONCE_SIZE);
  FillChar(ReceiverNonce[0], Length(ReceiverNonce), $11);
  FillChar(AssistantNonce[0], Length(AssistantNonce), $22);
  { The receiver runs patch 85, the assistant patch 90. Each side passes its
    own version first and the peer's second. }
  ReceiverContext := BuildAuthenticationContext(arReceiver, 'receiver',
    'assistant', ReceiverNonce, AssistantNonce, Binding,
    LETSASSIST_KNOWN_CAPABILITIES, LETSASSIST_KNOWN_CAPABILITIES,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR, 85,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR, 90);
  AssistantContext := BuildAuthenticationContext(arAssistant, 'assistant',
    'receiver', AssistantNonce, ReceiverNonce, Binding,
    LETSASSIST_KNOWN_CAPABILITIES, LETSASSIST_KNOWN_CAPABILITIES,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR, 90,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR, 85);
  Check(Length(ReceiverContext) = Length(AssistantContext),
    'Mixed-version transcripts have different lengths');
  Check(CompareMem(@ReceiverContext[0], @AssistantContext[0],
    Length(ReceiverContext)),
    'Peers running different patches derived different transcripts');
  { A peer misreporting the other side must still change the transcript, so a
    version downgrade cannot pass unnoticed. }
  BaselineContext := BuildAuthenticationContext(arReceiver, 'receiver',
    'assistant', ReceiverNonce, AssistantNonce, Binding,
    LETSASSIST_KNOWN_CAPABILITIES, LETSASSIST_KNOWN_CAPABILITIES,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR, 85,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR, 91);
  Check(not CompareMem(@ReceiverContext[0], @BaselineContext[0],
    Length(ReceiverContext)),
    'The peer version does not bind the authentication transcript');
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
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR,
    LETSASSIST_PROTOCOL_PATCH);
  ContextB := BuildAuthenticationContext(arReceiver, 'receiver', 'assistant',
    LocalNonce, PeerNonce, BindingB, LETSASSIST_KNOWN_CAPABILITIES,
    LETSASSIST_KNOWN_CAPABILITIES, LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR,
    LETSASSIST_PROTOCOL_PATCH);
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
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR,
    LETSASSIST_PROTOCOL_PATCH);
  ContextB := BuildAuthenticationContext(arReceiver, 'receiver', 'assistant',
    LocalNonce, PeerNonce, Binding, LETSASSIST_KNOWN_CAPABILITIES,
    LETSASSIST_KNOWN_CAPABILITIES xor
    LETSASSIST_CAPABILITY_CLIPBOARD_TEXT, LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR,
    LETSASSIST_PROTOCOL_PATCH);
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
    TestLogLinesValidation;
    TestCanonicalAuthenticationContext;
    TestCertificateChannelBinding;
    TestCapabilityAuthenticationBinding;
    TestVideoCodecNegotiation;
    TestUnknownMessageTypesAreSkipped;
    TestVersionTextMatchesTheNumbers;
    TestVersionCompatibilityRange;
    TestBothPeerVersionsBindAuthentication;
    WriteLn('LetsAssist protocol tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
