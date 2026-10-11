unit LetsAssistProtocol;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistVersion,
  SysUtils;

const
  LETSASSIST_PROTOCOL_MAJOR = LETSASSIST_VERSION_MAJOR;
  LETSASSIST_PROTOCOL_MINOR = LETSASSIST_VERSION_MINOR;
  LETSASSIST_PROTOCOL_PATCH = LETSASSIST_VERSION_PATCH;
  { Oldest minor this build can still negotiate with. Peers update
    independently once the software is distributed, so compatibility is a
    range rather than an equality: the patch never gates it, and features that
    only some builds have are gated by SESSION_CAPABILITIES instead. }
  LETSASSIST_PROTOCOL_MINIMUM_MINOR = 3;
  LETSASSIST_FRAME_HEADER_SIZE = 12;
  LETSASSIST_MAX_PAYLOAD_SIZE = 64 * 1024;
  LETSASSIST_AUTH_NONCE_SIZE = 32;
  LETSASSIST_MAX_AUTH_MESSAGE_SIZE = 4096;
  LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE = 16 * 1024;
  { One batch of log lines. Large enough that a backfill does not arrive in a
    hundred pieces, small enough that it cannot sit in front of a video frame
    for long on a slow uplink. }
  LETSASSIST_MAX_LOG_BATCH_SIZE = 8 * 1024;

type
  TSessionCapabilities = QWord;

const
  LETSASSIST_CAPABILITY_SCREEN_CAPTURE: TSessionCapabilities = $01;
  LETSASSIST_CAPABILITY_SCREEN_VIEW: TSessionCapabilities = $02;
  LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND: TSessionCapabilities = $04;
  LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE: TSessionCapabilities = $08;
  LETSASSIST_CAPABILITY_CLIPBOARD_TEXT: TSessionCapabilities = $10;
  LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND: TSessionCapabilities = $20;
  LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE: TSessionCapabilities = $40;
  LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND: TSessionCapabilities = $80;
  LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE: TSessionCapabilities = $100;
  { Video codecs are advertised as capabilities so peers agree on one instead
    of assuming it. Capabilities describe the current role: capture peers must
    produce the codec, viewing peers must consume it. Older peers ignore HEVC
    unless they explicitly advertised the reserved bit. }
  LETSASSIST_CAPABILITY_VIDEO_CODEC_H264: TSessionCapabilities = $200;
  LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC: TSessionCapabilities = $400;
  LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY: TSessionCapabilities = $800;
  LETSASSIST_CAPABILITY_LOG_ARCHIVE: TSessionCapabilities = $1000;
  LETSASSIST_CAPABILITY_LOG_COMPRESSION: TSessionCapabilities = $2000;
  LETSASSIST_CAPABILITY_FILE_TRANSFER: TSessionCapabilities = $4000;
  LETSASSIST_CAPABILITY_FILE_TRANSFER_V2: TSessionCapabilities = $8000;
  LETSASSIST_CAPABILITY_VIDEO_QUALITY: TSessionCapabilities = $40000;
  LETSASSIST_CAPABILITY_DESKTOP_WALLPAPER: TSessionCapabilities = $20000;
  LETSASSIST_CAPABILITY_FILE_TRANSFER_SHARED: TSessionCapabilities = $10000;
  { Informational session flags, authenticated with the capabilities transcript. }
  LETSASSIST_CAPABILITY_PROXY_STATUS: TSessionCapabilities = $80000;
  LETSASSIST_CAPABILITY_PROXY_ENABLED: TSessionCapabilities = $100000;
  { Authenticated codec catalog. Legacy HEVC can be withheld for conservative
    peers without removing HEVC from the explicit, capability-gated menu. }
  LETSASSIST_CAPABILITY_VIDEO_CODEC_SELECTION: TSessionCapabilities = $200000;
  LETSASSIST_CAPABILITY_VIDEO_PREFER_H264: TSessionCapabilities = $400000;
  LETSASSIST_CAPABILITY_H264_HARDWARE: TSessionCapabilities = $800000;
  LETSASSIST_CAPABILITY_H264_SOFTWARE: TSessionCapabilities = $1000000;
  LETSASSIST_CAPABILITY_HEVC_HARDWARE: TSessionCapabilities = $2000000;
  LETSASSIST_CAPABILITY_HEVC_SOFTWARE: TSessionCapabilities = $4000000;
  LETSASSIST_CAPABILITY_SCREEN_RESOLUTION: TSessionCapabilities = $8000000;
  LETSASSIST_CAPABILITY_CURSOR_IMAGES: TSessionCapabilities = $10000000;
  LETSASSIST_KNOWN_CAPABILITIES: TSessionCapabilities = $1FFFFFFF;

type
  { The codec both peers agreed on, expressed independently of the video
    layer's own enumeration so the protocol unit stays free of video types.
    The composition root maps it to the encoder's codec. }
  TNegotiatedVideoCodec = (
    nvcNone,
    nvcH264,
    nvcHevc
  );

  TVideoCodecProfile = (vcpNone, vcpH264Hardware, vcpH264Software,
    vcpHevcHardware, vcpHevcSoftware);
  TVideoCodecProfiles = set of TVideoCodecProfile;
  TCodecCommand = (ccRequest, ccApplied, ccError, ccBackend);

  EProtocolError = class(Exception);

  TMessageType = (
    mtHello = 1,
    mtProtocolVersion = 2,
    mtPing = 3,
    mtPong = 4,
    mtDisconnect = 5,
    mtAuthNonce = 6,
    mtOpaqueCredentialRequest = 7,
    mtOpaqueCredentialResponse = 8,
    mtOpaqueCredentialFinalization = 9,
    mtAuthenticationSuccess = 10,
    mtConsentRequest = 11,
    mtConsentGranted = 12,
    mtConsentDenied = 13,
    mtVideoReceiveReady = 14,
    mtControlRequest = 15,
    mtControlGranted = 16,
    mtControlDenied = 17,
    mtControlRevoked = 18,
    mtRemoteInputEvent = 19,
    mtClipboardText = 20,
    mtSessionCapabilities = 21,
    mtRemoteCursorState = 22,
    mtVideoKeyFrameRequest = 23,
    mtVideoReceiverFeedback = 24,
    { Diagnostic log lines from the assisted machine, so that one file can
      tell the whole story of a session instead of two that have to be put
      side by side by hand. Text, never pixels and never secrets. }
    mtLogLines = 25,
    mtVideoSenderActivity = 26,
    mtFileTransfer = 27,
    mtDesktopWallpaper = 28,
    mtVideoQuality = 29,
    mtVideoCodec = 30,
    mtScreenResolution = 31
  );

  { Timestamp is in the sender's video clock, never compared with local time.
    Idle certifies a live capture loop with no outstanding image to deliver. }
  TVideoSenderActivity = record
    Idle: Boolean;
    LastFrameTimestampMilliseconds: QWord;
  end;

  TVideoReceiverFeedback = record
    DisplayQueueMilliseconds: Word;
    DecodedFramesPerSecondTenths: Word;
    DisplayedFramesPerSecondTenths: Word;
    StaleFramesReplacedSinceLastReport: Word;
    CpuPercentTenths: Word;
  end;

  TProtocolVersion = record
    Major: Byte;
    Minor: Byte;
    Patch: Byte;
  end;

  TProtocolFrame = record
    Version: TProtocolVersion;
    MessageType: TMessageType;
    Payload: TBytes;
  end;

  TProtocolDecoder = class
  private
    FBuffer: TBytes;
    FLastSkippedMessageType: Word;
    FSkippedFrameCount: QWord;
    procedure RemovePrefix(ACount: SizeInt);
  public
    procedure Append(const AData: TBytes);
    procedure Clear;
    function BufferedByteCount: SizeInt;
    function TryReadFrame(out AFrame: TProtocolFrame): Boolean;
    { Frames whose message type this build does not implement, skipped rather
      than treated as fatal. Reported so a version mismatch stays visible in
      diagnostics instead of silently dropping traffic. }
    function SkippedFrameCount: QWord;
    function LastSkippedMessageType: Word;
  end;

function EncodeFrame(AMessageType: TMessageType;
  const APayload: TBytes): TBytes;
function EncodeTextMessage(AMessageType: TMessageType;
  const AText: UTF8String): TBytes;
function EncodeProtocolVersion: TBytes;
function EncodeSessionCapabilities(
  ACapabilities: TSessionCapabilities): TBytes;
function EncodeNonceMessage(AMessageType: TMessageType;
  ANonce: QWord): TBytes;
function EncodeAuthenticationMessage(AMessageType: TMessageType;
  const APayload: TBytes): TBytes;
function EncodeConsentMessage(AMessageType: TMessageType;
  const AReason: UTF8String = ''): TBytes;
function DecodeTextPayload(const AFrame: TProtocolFrame): UTF8String;
function DecodeProtocolVersion(const AFrame: TProtocolFrame): TProtocolVersion;
function IsCompatibleProtocolVersion(
  const AVersion: TProtocolVersion): Boolean;
function ProtocolVersionText(const AVersion: TProtocolVersion): string;
{ Picks the best codec both peers advertise, preferring the one that costs
  fewer bits for the same quality: the constrained side of a remote assistance
  session is normally the assisted peer's uplink. }
function NegotiateVideoCodec(ALocalCapabilities,
  APeerCapabilities: TSessionCapabilities): TNegotiatedVideoCodec;
function NegotiatedVideoCodecName(ACodec: TNegotiatedVideoCodec): string;
function CodecProfileCapabilities(const Profiles: TVideoCodecProfiles): TSessionCapabilities;
function SessionCodecProfiles(Local, Peer: TSessionCapabilities): TVideoCodecProfiles;
function DefaultCodecProfile(Local, Peer: TSessionCapabilities): TVideoCodecProfile;
function CodecProfileCodec(Profile: TVideoCodecProfile): TNegotiatedVideoCodec;
function CodecProfileName(Profile: TVideoCodecProfile): string;
function CodecMonitorName(Codec: TNegotiatedVideoCodec; Profile: TVideoCodecProfile): string;
function EncodeCodecCommand(Command: TCodecCommand; Revision: Cardinal; Profile: TVideoCodecProfile): UTF8String;
function DecodeCodecCommand(const Text: UTF8String; out Command: TCodecCommand;
  out Revision: Cardinal; out Profile: TVideoCodecProfile): Boolean;

function DecodeSessionCapabilities(
  const AFrame: TProtocolFrame): TSessionCapabilities;
function DecodeNonce(const AFrame: TProtocolFrame): QWord;
function DecodeAuthenticationPayload(const AFrame: TProtocolFrame): TBytes;
function DecodeConsentReason(const AFrame: TProtocolFrame): UTF8String;
function EncodeVideoControlMessage(AMessageType: TMessageType): TBytes;
procedure DecodeVideoControlMessage(const AFrame: TProtocolFrame);
function EncodeVideoReceiverFeedback(const AFeedback: TVideoReceiverFeedback): TBytes;
function DecodeVideoReceiverFeedback(const AFrame: TProtocolFrame): TVideoReceiverFeedback;
function EncodeVideoSenderActivity(const AActivity: TVideoSenderActivity): TBytes;
function DecodeVideoSenderActivity(const AFrame: TProtocolFrame): TVideoSenderActivity;
function EncodeControlPermissionMessage(AMessageType: TMessageType;
  const AReason: UTF8String = ''): TBytes;
function DecodeControlPermissionReason(const AFrame: TProtocolFrame): UTF8String;
function EncodeClipboardText(const AText: UTF8String): TBytes;
function DecodeClipboardText(const AFrame: TProtocolFrame): UTF8String;
{ One batch of diagnostic log lines, separated by line feeds.

  Held to plain text on purpose. A log is read by a person, and the moment a
  batch can carry anything else it becomes a way to move something else. }
function EncodeLogLines(const AText: UTF8String): TBytes;
function DecodeLogLines(const AFrame: TProtocolFrame): UTF8String;
function MessageTypeName(AMessageType: TMessageType): string;
function SessionCapabilitiesDescription(
  ACapabilities: TSessionCapabilities): string;

implementation

const
  FRAME_MAGIC: array[0..3] of Byte = ($4C, $41, $53, $31);

function ReadUInt16BE(const AData: TBytes; AOffset: SizeInt): Word;
begin
  Result := (Word(AData[AOffset]) shl 8) or AData[AOffset + 1];
end;

function ReadUInt32BE(const AData: TBytes; AOffset: SizeInt): Cardinal;
begin
  Result := (Cardinal(AData[AOffset]) shl 24) or
    (Cardinal(AData[AOffset + 1]) shl 16) or
    (Cardinal(AData[AOffset + 2]) shl 8) or AData[AOffset + 3];
end;

procedure WriteUInt16BE(var AData: TBytes; AOffset: SizeInt; AValue: Word);
begin
  AData[AOffset] := Byte(AValue shr 8);
  AData[AOffset + 1] := Byte(AValue);
end;

procedure WriteUInt32BE(var AData: TBytes; AOffset: SizeInt;
  AValue: Cardinal);
begin
  AData[AOffset] := Byte(AValue shr 24);
  AData[AOffset + 1] := Byte(AValue shr 16);
  AData[AOffset + 2] := Byte(AValue shr 8);
  AData[AOffset + 3] := Byte(AValue);
end;

function IsKnownMessageType(AValue: Word): Boolean;
begin
  Result := (AValue >= Ord(Low(TMessageType))) and
    (AValue <= Ord(High(TMessageType)));
end;

procedure TProtocolDecoder.RemovePrefix(ACount: SizeInt);
var
  Remaining: SizeInt;
begin
  Remaining := Length(FBuffer) - ACount;
  if Remaining > 0 then
    Move(FBuffer[ACount], FBuffer[0], Remaining);
  SetLength(FBuffer, Remaining);
end;

procedure TProtocolDecoder.Append(const AData: TBytes);
var
  PreviousLength: SizeInt;
begin
  if Length(AData) = 0 then
    Exit;
  if Length(FBuffer) + Length(AData) >
    LETSASSIST_FRAME_HEADER_SIZE + LETSASSIST_MAX_PAYLOAD_SIZE then
    raise EProtocolError.Create('Protocol receive buffer limit exceeded');
  PreviousLength := Length(FBuffer);
  SetLength(FBuffer, PreviousLength + Length(AData));
  Move(AData[0], FBuffer[PreviousLength], Length(AData));
end;

procedure TProtocolDecoder.Clear;
begin
  SetLength(FBuffer, 0);
  FSkippedFrameCount := 0;
  FLastSkippedMessageType := 0;
end;

function TProtocolDecoder.BufferedByteCount: SizeInt;
begin
  Result := Length(FBuffer);
end;

function TProtocolDecoder.SkippedFrameCount: QWord;
begin
  Result := FSkippedFrameCount;
end;

function TProtocolDecoder.LastSkippedMessageType: Word;
begin
  Result := FLastSkippedMessageType;
end;

function TProtocolDecoder.TryReadFrame(out AFrame: TProtocolFrame): Boolean;
var
  MessageValue: Word;
  PayloadLength: Cardinal;
  TotalLength: QWord;
begin
  Result := False;
  AFrame := Default(TProtocolFrame);
  repeat
    if Length(FBuffer) < LETSASSIST_FRAME_HEADER_SIZE then
      Exit;

    if not CompareMem(@FBuffer[0], @FRAME_MAGIC[0], Length(FRAME_MAGIC)) then
      raise EProtocolError.Create('Invalid LetsAssist frame magic');

    { The declared length is validated, and the frame fully buffered, before
      the message type is examined. Skipping an unknown frame means trusting
      that length to find the next one, so it must be bounded and complete
      first or the stream would desynchronise. }
    PayloadLength := ReadUInt32BE(FBuffer, 8);
    if PayloadLength > LETSASSIST_MAX_PAYLOAD_SIZE then
      raise EProtocolError.CreateFmt('Payload exceeds %d bytes',
        [LETSASSIST_MAX_PAYLOAD_SIZE]);
    TotalLength := QWord(LETSASSIST_FRAME_HEADER_SIZE) + PayloadLength;
    if QWord(Length(FBuffer)) < TotalLength then
      Exit;

    MessageValue := ReadUInt16BE(FBuffer, 6);
    if not IsKnownMessageType(MessageValue) then
    begin
      { A newer peer may send messages this build does not implement. They are
        skipped rather than fatal, because otherwise no message could ever be
        added without breaking every peer already in the field. A known type
        arriving out of order remains an error: that is a protocol violation,
        not a version difference. }
      Inc(FSkippedFrameCount);
      FLastSkippedMessageType := MessageValue;
      RemovePrefix(TotalLength);
      Continue;
    end;

    AFrame.Version.Major := FBuffer[4];
    AFrame.Version.Minor := FBuffer[5];
    AFrame.MessageType := TMessageType(MessageValue);
    SetLength(AFrame.Payload, PayloadLength);
    if PayloadLength > 0 then
      Move(FBuffer[LETSASSIST_FRAME_HEADER_SIZE], AFrame.Payload[0],
        PayloadLength);
    RemovePrefix(TotalLength);
    Result := True;
    Exit;
  until False;
end;

function EncodeFrame(AMessageType: TMessageType;
  const APayload: TBytes): TBytes;
begin
  Result := nil;
  if Length(APayload) > LETSASSIST_MAX_PAYLOAD_SIZE then
    raise EProtocolError.CreateFmt('Payload exceeds %d bytes',
      [LETSASSIST_MAX_PAYLOAD_SIZE]);
  SetLength(Result, LETSASSIST_FRAME_HEADER_SIZE + Length(APayload));
  Move(FRAME_MAGIC[0], Result[0], Length(FRAME_MAGIC));
  Result[4] := LETSASSIST_PROTOCOL_MAJOR;
  Result[5] := LETSASSIST_PROTOCOL_MINOR;
  WriteUInt16BE(Result, 6, Ord(AMessageType));
  WriteUInt32BE(Result, 8, Length(APayload));
  if Length(APayload) > 0 then
    Move(APayload[0], Result[LETSASSIST_FRAME_HEADER_SIZE],
      Length(APayload));
end;

function EncodeTextMessage(AMessageType: TMessageType;
  const AText: UTF8String): TBytes;
var
  Payload: TBytes;
begin
  Result := nil;
  SetLength(Payload, Length(AText));
  if Length(AText) > 0 then
    Move(AText[1], Payload[0], Length(AText));
  Result := EncodeFrame(AMessageType, Payload);
end;

{ The UTF-8 walk itself, which is the same wherever text arrives from the
  other machine. The subject names what is being checked, so a refusal says
  which message was malformed rather than only that something was. }
procedure ValidateUtf8Text(const AText: UTF8String; const ASubject: string);
var
  ByteValue: Byte;
  CodePoint: Cardinal;
  ContinuationCount: Integer;
  Index: SizeInt;
  MinimumCodePoint: Cardinal;
begin
  Index := 1;
  while Index <= Length(AText) do
  begin
    ByteValue := Byte(AText[Index]);
    if ByteValue = 0 then
      raise EProtocolError.Create(ASubject + ' contains a NUL character');
    if ByteValue < $80 then
    begin
      Inc(Index);
      Continue;
    end;
    if (ByteValue >= $C2) and (ByteValue <= $DF) then
    begin
      ContinuationCount := 1;
      CodePoint := ByteValue and $1F;
      MinimumCodePoint := $80;
    end
    else if (ByteValue >= $E0) and (ByteValue <= $EF) then
    begin
      ContinuationCount := 2;
      CodePoint := ByteValue and $0F;
      MinimumCodePoint := $800;
    end
    else if (ByteValue >= $F0) and (ByteValue <= $F4) then
    begin
      ContinuationCount := 3;
      CodePoint := ByteValue and $07;
      MinimumCodePoint := $10000;
    end
    else
      raise EProtocolError.Create(ASubject + ' is not valid UTF-8');
    if Index + ContinuationCount > Length(AText) then
      raise EProtocolError.Create(ASubject + ' is not valid UTF-8');
    while ContinuationCount > 0 do
    begin
      Inc(Index);
      ByteValue := Byte(AText[Index]);
      if (ByteValue and $C0) <> $80 then
        raise EProtocolError.Create(ASubject + ' is not valid UTF-8');
      CodePoint := (CodePoint shl 6) or (ByteValue and $3F);
      Dec(ContinuationCount);
    end;
    if (CodePoint < MinimumCodePoint) or (CodePoint > $10FFFF) or
      ((CodePoint >= $D800) and (CodePoint <= $DFFF)) then
      raise EProtocolError.Create(ASubject + ' is not valid UTF-8');
    Inc(Index);
  end;
end;

procedure ValidateClipboardUtf8(const AText: UTF8String);
begin
  if Length(AText) > LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE then
    raise EProtocolError.CreateFmt('Clipboard text exceeds %d UTF-8 bytes',
      [LETSASSIST_MAX_CLIPBOARD_TEXT_SIZE]);
  ValidateUtf8Text(AText, 'Clipboard text');
end;

function EncodeClipboardText(const AText: UTF8String): TBytes;
begin
  ValidateClipboardUtf8(AText);
  Result := EncodeTextMessage(mtClipboardText, AText);
end;

{ A log batch is checked the same way clipboard text is - valid UTF-8 and
  bounded - because it arrives from the other machine, and everything that
  arrives from the other machine is checked. }
procedure ValidateLogBatch(const AText: UTF8String);
begin
  if Length(AText) > LETSASSIST_MAX_LOG_BATCH_SIZE then
    raise EProtocolError.CreateFmt('Log batch exceeds %d UTF-8 bytes',
      [LETSASSIST_MAX_LOG_BATCH_SIZE]);
  ValidateUtf8Text(AText, 'Log batch');
end;

function EncodeLogLines(const AText: UTF8String): TBytes;
begin
  ValidateLogBatch(AText);
  Result := EncodeTextMessage(mtLogLines, AText);
end;

function DecodeLogLines(const AFrame: TProtocolFrame): UTF8String;
begin
  if AFrame.MessageType <> mtLogLines then
    raise EProtocolError.Create('Frame is not a log lines message');
  Result := DecodeTextPayload(AFrame);
  ValidateLogBatch(Result);
end;

function DecodeClipboardText(const AFrame: TProtocolFrame): UTF8String;
begin
  if AFrame.MessageType <> mtClipboardText then
    raise EProtocolError.Create('Frame is not a clipboard text message');
  Result := DecodeTextPayload(AFrame);
  ValidateClipboardUtf8(Result);
end;

function EncodeProtocolVersion: TBytes;
var
  Payload: TBytes;
begin
  Result := nil;
  SetLength(Payload, 3);
  Payload[0] := LETSASSIST_PROTOCOL_MAJOR;
  Payload[1] := LETSASSIST_PROTOCOL_MINOR;
  Payload[2] := LETSASSIST_PROTOCOL_PATCH;
  Result := EncodeFrame(mtProtocolVersion, Payload);
end;

function NegotiateVideoCodec(ALocalCapabilities,
  APeerCapabilities: TSessionCapabilities): TNegotiatedVideoCodec;
var
  Common: TSessionCapabilities;
begin
  if (ALocalCapabilities and APeerCapabilities and LETSASSIST_CAPABILITY_VIDEO_CODEC_SELECTION)<>0 then
    Exit(CodecProfileCodec(DefaultCodecProfile(ALocalCapabilities,APeerCapabilities)));
  Common := ALocalCapabilities and APeerCapabilities;
  if (Common and LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC) <> 0 then
    Result := nvcHevc
  else if (Common and LETSASSIST_CAPABILITY_VIDEO_CODEC_H264) <> 0 then
    Result := nvcH264
  else
    Result := nvcNone;
end;

const ProfileCaps: array[vcpH264Hardware..vcpHevcSoftware] of TSessionCapabilities =
  ($800000,$1000000,$2000000,$4000000);
function CodecProfileCapabilities(const Profiles: TVideoCodecProfiles): TSessionCapabilities;
var P: TVideoCodecProfile;
begin Result:=0;for P:=vcpH264Hardware to vcpHevcSoftware do
  if P in Profiles then Result:=Result or ProfileCaps[P];end;
function SessionCodecProfiles(Local, Peer: TSessionCapabilities): TVideoCodecProfiles;
var P: TVideoCodecProfile;
begin Result:=[];
 if (Local and Peer and LETSASSIST_CAPABILITY_VIDEO_CODEC_SELECTION)=0 then Exit;
 for P:=vcpH264Hardware to vcpHevcSoftware do
   if (Local and Peer and ProfileCaps[P])<>0 then Include(Result,P);
end;
function DefaultCodecProfile(Local, Peer: TSessionCapabilities): TVideoCodecProfile;
var Available: TVideoCodecProfiles;Prefer: Boolean;
begin
 Available:=SessionCodecProfiles(Local,Peer);
 Prefer:=((Local or Peer) and LETSASSIST_CAPABILITY_VIDEO_PREFER_H264)<>0;
 if not Prefer then begin
   if vcpHevcHardware in Available then Exit(vcpHevcHardware);
   if vcpHevcSoftware in Available then Exit(vcpHevcSoftware);
 end;
 if vcpH264Hardware in Available then Exit(vcpH264Hardware);
 if vcpH264Software in Available then Exit(vcpH264Software);
 if vcpHevcHardware in Available then Exit(vcpHevcHardware);
 if vcpHevcSoftware in Available then Exit(vcpHevcSoftware);
 Result:=vcpNone;
end;
function CodecProfileCodec(Profile: TVideoCodecProfile): TNegotiatedVideoCodec;
begin case Profile of
 vcpH264Hardware,vcpH264Software:Result:=nvcH264;
 vcpHevcHardware,vcpHevcSoftware:Result:=nvcHevc;
 else Result:=nvcNone;end;end;
function CodecProfileName(Profile: TVideoCodecProfile): string;
begin case Profile of
 vcpH264Hardware:Result:='H.264 hardware';vcpH264Software:Result:='H.264 software';
 vcpHevcHardware:Result:='H.265 hardware';vcpHevcSoftware:Result:='H.265 software';
 else Result:='None';end;end;
function CodecMonitorName(Codec: TNegotiatedVideoCodec; Profile: TVideoCodecProfile): string;
begin
 Result:=NegotiatedVideoCodecName(Codec);
 if Codec=nvcHevc then Result:='H.265';
 if CodecProfileCodec(Profile)<>Codec then Exit;
 if Profile in [vcpH264Software,vcpHevcSoftware] then Result:=Result+' sw'
 else if Profile in [vcpH264Hardware,vcpHevcHardware] then Result:=Result+' hw';
end;
function EncodeCodecCommand(Command: TCodecCommand; Revision: Cardinal; Profile: TVideoCodecProfile): UTF8String;
const Names: array[TCodecCommand] of string=('request','applied','error','backend');
begin
 if (Revision=0) or (Profile=vcpNone) then raise EProtocolError.Create('Invalid codec command');
 Result:=UTF8String(Names[Command]+':'+IntToStr(Revision)+':'+IntToStr(Ord(Profile)));
end;
function DecodeCodecCommand(const Text: UTF8String; out Command: TCodecCommand;
 out Revision: Cardinal; out Profile: TVideoCodecProfile): Boolean;
var I,J,K: SizeInt; R: QWord; P: LongInt; Prefix:string;
begin
 Result:=False;Revision:=0;Profile:=vcpNone;Command:=ccError;
 if (Length(Text)>40) or (Length(Text)<9) then Exit;
 I:=Pos(':',Text);if I=0 then Exit;J:=I+1;
 while (J<=Length(Text)) and (Text[J]<>':') do Inc(J);
 if (J>I+11) or (J=I+1) or (J>=Length(Text)) then Exit;
 for K:=I+1 to J-1 do if not (Text[K] in ['0'..'9']) then Exit;
 if not TryStrToQWord(Copy(Text,I+1,J-I-1),R) or (R=0) or (R>High(Cardinal)) then Exit;
 if (Length(Text)<>J+1) or not (Text[J+1] in ['1'..'4']) then Exit;
 P:=Ord(Text[J+1])-Ord('0');Prefix:=Copy(Text,1,I-1);
 if Prefix='request' then Command:=ccRequest else if Prefix='applied' then Command:=ccApplied
 else if Prefix='error' then Command:=ccError
 else if Prefix='backend' then Command:=ccBackend else Exit;
 Revision:=R;Profile:=TVideoCodecProfile(P);Result:=True;
end;

function NegotiatedVideoCodecName(ACodec: TNegotiatedVideoCodec): string;
begin
  case ACodec of
    nvcH264: Result := 'H.264';
    nvcHevc: Result := 'H.265/HEVC';
  else
    Result := 'none';
  end;
end;

function IsCompatibleProtocolVersion(
  const AVersion: TProtocolVersion): Boolean;
begin
  { A newer peer is accepted: it is responsible for speaking a subset this
    build understands, which unknown-message skipping and capability
    negotiation together make possible. }
  Result := (AVersion.Major = LETSASSIST_PROTOCOL_MAJOR) and
    (AVersion.Minor >= LETSASSIST_PROTOCOL_MINIMUM_MINOR);
end;

function ProtocolVersionText(const AVersion: TProtocolVersion): string;
begin
  Result := Format('%d.%d.%d',
    [AVersion.Major, AVersion.Minor, AVersion.Patch]);
end;

function EncodeSessionCapabilities(
  ACapabilities: TSessionCapabilities): TBytes;
var
  Index: Integer;
  Payload: TBytes;
begin
  Result := nil;
  SetLength(Payload, SizeOf(TSessionCapabilities));
  for Index := 0 to High(Payload) do
    Payload[Index] := Byte(ACapabilities shr ((High(Payload) - Index) * 8));
  Result := EncodeFrame(mtSessionCapabilities, Payload);
end;

function EncodeNonceMessage(AMessageType: TMessageType;
  ANonce: QWord): TBytes;
var
  Index: Integer;
  Payload: TBytes;
begin
  Result := nil;
  if not (AMessageType in [mtPing, mtPong]) then
    raise EProtocolError.Create('Nonce payload is valid only for PING/PONG');
  SetLength(Payload, SizeOf(ANonce));
  for Index := 0 to 7 do
    Payload[Index] := Byte(ANonce shr ((7 - Index) * 8));
  Result := EncodeFrame(AMessageType, Payload);
end;

function DecodeTextPayload(const AFrame: TProtocolFrame): UTF8String;
begin
  SetLength(Result, Length(AFrame.Payload));
  if Length(Result) > 0 then
    Move(AFrame.Payload[0], Result[1], Length(Result));
end;

function DecodeProtocolVersion(
  const AFrame: TProtocolFrame): TProtocolVersion;
begin
  if (AFrame.MessageType <> mtProtocolVersion) or
    (Length(AFrame.Payload) <> 3) then
    raise EProtocolError.Create('Invalid PROTOCOL_VERSION payload');
  Result.Major := AFrame.Payload[0];
  Result.Minor := AFrame.Payload[1];
  Result.Patch := AFrame.Payload[2];
end;

function DecodeSessionCapabilities(
  const AFrame: TProtocolFrame): TSessionCapabilities;
var
  Index: Integer;
begin
  if (AFrame.MessageType <> mtSessionCapabilities) or
    (Length(AFrame.Payload) <> SizeOf(TSessionCapabilities)) then
    raise EProtocolError.Create('Invalid SESSION_CAPABILITIES payload');
  Result := 0;
  for Index := 0 to High(AFrame.Payload) do
    Result := (Result shl 8) or AFrame.Payload[Index];
end;

function DecodeNonce(const AFrame: TProtocolFrame): QWord;
var
  Index: Integer;
begin
  if not (AFrame.MessageType in [mtPing, mtPong]) or
    (Length(AFrame.Payload) <> SizeOf(QWord)) then
    raise EProtocolError.Create('Invalid PING/PONG payload');
  Result := 0;
  for Index := 0 to 7 do
    Result := (Result shl 8) or AFrame.Payload[Index];
end;

function EncodeAuthenticationMessage(AMessageType: TMessageType;
  const APayload: TBytes): TBytes;
begin
  if AMessageType = mtAuthNonce then
  begin
    if Length(APayload) <> LETSASSIST_AUTH_NONCE_SIZE then
      raise EProtocolError.Create('Invalid AUTH_NONCE payload');
  end
  else if AMessageType in [mtOpaqueCredentialRequest,
    mtOpaqueCredentialResponse, mtOpaqueCredentialFinalization] then
  begin
    if (Length(APayload) = 0) or
      (Length(APayload) > LETSASSIST_MAX_AUTH_MESSAGE_SIZE) then
      raise EProtocolError.Create('Invalid OPAQUE message payload');
  end
  else if AMessageType = mtAuthenticationSuccess then
  begin
    if Length(APayload) <> 0 then
      raise EProtocolError.Create('Invalid AUTHENTICATION_SUCCESS payload');
  end
  else
    raise EProtocolError.Create('Message is not an authentication message');
  Result := EncodeFrame(AMessageType, APayload);
end;

function DecodeAuthenticationPayload(const AFrame: TProtocolFrame): TBytes;
begin
  if AFrame.MessageType = mtAuthNonce then
  begin
    if Length(AFrame.Payload) <> LETSASSIST_AUTH_NONCE_SIZE then
      raise EProtocolError.Create('Invalid AUTH_NONCE payload');
  end
  else if AFrame.MessageType in [mtOpaqueCredentialRequest,
    mtOpaqueCredentialResponse, mtOpaqueCredentialFinalization] then
  begin
    if (Length(AFrame.Payload) = 0) or
      (Length(AFrame.Payload) > LETSASSIST_MAX_AUTH_MESSAGE_SIZE) then
      raise EProtocolError.Create('Invalid OPAQUE message payload');
  end
  else if AFrame.MessageType = mtAuthenticationSuccess then
  begin
    if Length(AFrame.Payload) <> 0 then
      raise EProtocolError.Create('Invalid AUTHENTICATION_SUCCESS payload');
  end
  else
    raise EProtocolError.Create('Frame is not an authentication message');
  Result := Copy(AFrame.Payload);
end;

function EncodeConsentMessage(AMessageType: TMessageType;
  const AReason: UTF8String): TBytes;
begin
  if AMessageType in [mtConsentRequest, mtConsentGranted] then
  begin
    if Length(AReason) <> 0 then
      raise EProtocolError.Create('Consent message payload must be empty');
    Result := EncodeFrame(AMessageType, nil);
  end
  else if AMessageType = mtConsentDenied then
  begin
    if Length(AReason) > 256 then
      raise EProtocolError.Create('Consent denial reason is too long');
    Result := EncodeTextMessage(AMessageType, AReason);
  end
  else
    raise EProtocolError.Create('Message is not a consent message');
end;

function DecodeConsentReason(const AFrame: TProtocolFrame): UTF8String;
begin
  if AFrame.MessageType in [mtConsentRequest, mtConsentGranted] then
  begin
    if Length(AFrame.Payload) <> 0 then
      raise EProtocolError.Create('Consent message payload must be empty');
    Result := '';
  end
  else if AFrame.MessageType = mtConsentDenied then
  begin
    if Length(AFrame.Payload) > 256 then
      raise EProtocolError.Create('Consent denial reason is too long');
    Result := DecodeTextPayload(AFrame);
  end
  else
    raise EProtocolError.Create('Frame is not a consent message');
end;

function EncodeVideoControlMessage(AMessageType: TMessageType): TBytes;
begin
  if not (AMessageType in [mtVideoReceiveReady,
    mtVideoKeyFrameRequest]) then
    raise EProtocolError.Create('Message is not a video control message');
  Result := EncodeFrame(AMessageType, nil);
end;

procedure DecodeVideoControlMessage(const AFrame: TProtocolFrame);
begin
  if not (AFrame.MessageType in [mtVideoReceiveReady,
    mtVideoKeyFrameRequest]) then
    raise EProtocolError.Create('Frame is not a video control message');
  if Length(AFrame.Payload) <> 0 then
      raise EProtocolError.Create('Video control message payload must be empty');
end;

function EncodeVideoReceiverFeedback(
  const AFeedback: TVideoReceiverFeedback): TBytes;
var
  Payload: TBytes;
begin
  SetLength(Payload, 10);
  WriteUInt16BE(Payload, 0, AFeedback.DisplayQueueMilliseconds);
  WriteUInt16BE(Payload, 2, AFeedback.DecodedFramesPerSecondTenths);
  WriteUInt16BE(Payload, 4, AFeedback.DisplayedFramesPerSecondTenths);
  WriteUInt16BE(Payload, 6, AFeedback.StaleFramesReplacedSinceLastReport);
  WriteUInt16BE(Payload, 8, AFeedback.CpuPercentTenths);
  Result := EncodeFrame(mtVideoReceiverFeedback, Payload);
end;

function DecodeVideoReceiverFeedback(
  const AFrame: TProtocolFrame): TVideoReceiverFeedback;
begin
  if (AFrame.MessageType <> mtVideoReceiverFeedback) or
    (Length(AFrame.Payload) <> 10) then
    raise EProtocolError.Create('Invalid VIDEO_RECEIVER_FEEDBACK payload');
  Result := Default(TVideoReceiverFeedback);
  Result.DisplayQueueMilliseconds := ReadUInt16BE(AFrame.Payload, 0);
  Result.DecodedFramesPerSecondTenths := ReadUInt16BE(AFrame.Payload, 2);
  Result.DisplayedFramesPerSecondTenths := ReadUInt16BE(AFrame.Payload, 4);
  Result.StaleFramesReplacedSinceLastReport := ReadUInt16BE(AFrame.Payload, 6);
  Result.CpuPercentTenths := ReadUInt16BE(AFrame.Payload, 8);
  if Result.CpuPercentTenths > 1000 then
    raise EProtocolError.Create('VIDEO_RECEIVER_FEEDBACK CPU is invalid');
end;

function EncodeVideoSenderActivity(const AActivity: TVideoSenderActivity): TBytes;
var
  Payload: TBytes;
  Index: Integer;
  Timestamp: QWord;
begin
  SetLength(Payload, 9);
  Payload[0] := Ord(AActivity.Idle);
  Timestamp := AActivity.LastFrameTimestampMilliseconds;
  for Index := 8 downto 1 do
  begin
    Payload[Index] := Byte(Timestamp);
    Timestamp := Timestamp shr 8;
  end;
  Result := EncodeFrame(mtVideoSenderActivity, Payload);
end;

function DecodeVideoSenderActivity(const AFrame: TProtocolFrame): TVideoSenderActivity;
var
  Index: Integer;
begin
  if (AFrame.MessageType <> mtVideoSenderActivity) or
    (Length(AFrame.Payload) <> 9) then
    raise EProtocolError.Create('Invalid VIDEO_SENDER_ACTIVITY payload');
  if AFrame.Payload[0] > 1 then
    raise EProtocolError.Create('Invalid VIDEO_SENDER_ACTIVITY idle flag');
  Result := Default(TVideoSenderActivity);
  Result.Idle := AFrame.Payload[0] = 1;
  for Index := 1 to 8 do
    Result.LastFrameTimestampMilliseconds :=
      (Result.LastFrameTimestampMilliseconds shl 8) or AFrame.Payload[Index];
  if Result.Idle and (Result.LastFrameTimestampMilliseconds = 0) then
    raise EProtocolError.Create('Idle sender activity requires a video frame');
end;

function EncodeControlPermissionMessage(AMessageType: TMessageType;
  const AReason: UTF8String): TBytes;
begin
  if AMessageType in [mtControlRequest, mtControlGranted] then
  begin
    if Length(AReason) <> 0 then
      raise EProtocolError.Create(
        'Control request/grant payload must be empty');
    Result := EncodeFrame(AMessageType, nil);
  end
  else if AMessageType in [mtControlDenied, mtControlRevoked] then
  begin
    if Length(AReason) > 256 then
      raise EProtocolError.Create('Control permission reason is too long');
    Result := EncodeTextMessage(AMessageType, AReason);
  end
  else
    raise EProtocolError.Create('Message is not a control permission message');
end;

function DecodeControlPermissionReason(
  const AFrame: TProtocolFrame): UTF8String;
begin
  if AFrame.MessageType in [mtControlRequest, mtControlGranted] then
  begin
    if Length(AFrame.Payload) <> 0 then
      raise EProtocolError.Create(
        'Control request/grant payload must be empty');
    Result := '';
  end
  else if AFrame.MessageType in [mtControlDenied, mtControlRevoked] then
  begin
    if Length(AFrame.Payload) > 256 then
      raise EProtocolError.Create('Control permission reason is too long');
    Result := DecodeTextPayload(AFrame);
  end
  else
    raise EProtocolError.Create('Frame is not a control permission message');
end;

function MessageTypeName(AMessageType: TMessageType): string;
begin
  case AMessageType of
    mtHello:
      Result := 'HELLO';
    mtProtocolVersion:
      Result := 'PROTOCOL_VERSION';
    mtPing:
      Result := 'PING';
    mtPong:
      Result := 'PONG';
    mtDisconnect:
      Result := 'DISCONNECT';
    mtAuthNonce:
      Result := 'AUTH_NONCE';
    mtOpaqueCredentialRequest:
      Result := 'OPAQUE_CREDENTIAL_REQUEST';
    mtOpaqueCredentialResponse:
      Result := 'OPAQUE_CREDENTIAL_RESPONSE';
    mtOpaqueCredentialFinalization:
      Result := 'OPAQUE_CREDENTIAL_FINALIZATION';
    mtAuthenticationSuccess:
      Result := 'AUTHENTICATION_SUCCESS';
    mtConsentRequest:
      Result := 'CONSENT_REQUEST';
    mtConsentGranted:
      Result := 'CONSENT_GRANTED';
    mtConsentDenied:
      Result := 'CONSENT_DENIED';
    mtVideoReceiveReady:
      Result := 'VIDEO_RECEIVE_READY';
    mtControlRequest:
      Result := 'CONTROL_REQUEST';
    mtControlGranted:
      Result := 'CONTROL_GRANTED';
    mtControlDenied:
      Result := 'CONTROL_DENIED';
    mtControlRevoked:
      Result := 'CONTROL_REVOKED';
    mtRemoteInputEvent:
      Result := 'REMOTE_INPUT_EVENT';
    mtClipboardText:
      Result := 'CLIPBOARD_TEXT';
    mtSessionCapabilities:
      Result := 'SESSION_CAPABILITIES';
    mtRemoteCursorState:
      Result := 'REMOTE_CURSOR_STATE';
    mtVideoKeyFrameRequest:
      Result := 'VIDEO_KEYFRAME_REQUEST';
    mtVideoReceiverFeedback:
      Result := 'VIDEO_RECEIVER_FEEDBACK';
    mtVideoSenderActivity:
      Result := 'VIDEO_SENDER_ACTIVITY';
    mtLogLines:
      Result := 'LOG_LINES';
    mtVideoQuality: Result := 'VIDEO_QUALITY';
    mtScreenResolution: Result := 'SCREEN_RESOLUTION';
    mtVideoCodec: Result := 'VIDEO_CODEC';
    mtDesktopWallpaper: Result := 'DESKTOP_WALLPAPER';
    mtFileTransfer:
      Result := 'FILE_TRANSFER';
  end;
end;

function SessionCapabilitiesDescription(
  ACapabilities: TSessionCapabilities): string;
var
  UnknownCapabilities: TSessionCapabilities;

  procedure AppendCapability(const AName: string);
  begin
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + AName;
  end;

begin
  Result := '';
  if (ACapabilities and LETSASSIST_CAPABILITY_SCREEN_CAPTURE) <> 0 then
    AppendCapability('screen-capture');
  if (ACapabilities and LETSASSIST_CAPABILITY_SCREEN_VIEW) <> 0 then
    AppendCapability('screen-view');
  if (ACapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND) <> 0 then
    AppendCapability('remote-input-send');
  if (ACapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE) <> 0 then
    AppendCapability('remote-input-receive');
  if (ACapabilities and LETSASSIST_CAPABILITY_CLIPBOARD_TEXT) <> 0 then
    AppendCapability('clipboard-text');
  if (ACapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND) <> 0 then
    AppendCapability('remote-cursor-send');
  if (ACapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE) <> 0 then
    AppendCapability('remote-cursor-receive');
  if (ACapabilities and LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND) <> 0 then
    AppendCapability('video-feedback-send');
  if (ACapabilities and LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE) <> 0 then
    AppendCapability('video-feedback-receive');
  if (ACapabilities and LETSASSIST_CAPABILITY_VIDEO_CODEC_H264) <> 0 then
    AppendCapability('video-codec-h264');
  if (ACapabilities and LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC) <> 0 then
    AppendCapability('video-codec-hevc');
  if (ACapabilities and LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY) <> 0 then
    AppendCapability('video-sender-activity');
  if (ACapabilities and LETSASSIST_CAPABILITY_LOG_COMPRESSION) <> 0 then
    AppendCapability('log-compression-zlib');
  if (ACapabilities and LETSASSIST_CAPABILITY_FILE_TRANSFER) <> 0 then
    AppendCapability('file-transfer');
  if (ACapabilities and LETSASSIST_CAPABILITY_FILE_TRANSFER_V2) <> 0 then
    AppendCapability('files-v2');
  if (ACapabilities and LETSASSIST_CAPABILITY_FILE_TRANSFER_SHARED) <> 0 then
    AppendCapability('files-shared');
  if (ACapabilities and LETSASSIST_CAPABILITY_DESKTOP_WALLPAPER) <> 0 then
    AppendCapability('desktop-wallpaper');
  if (ACapabilities and LETSASSIST_CAPABILITY_VIDEO_QUALITY) <> 0 then
    AppendCapability('video-quality');
  if (ACapabilities and LETSASSIST_CAPABILITY_PROXY_STATUS) <> 0 then AppendCapability('proxy-status');
  if (ACapabilities and LETSASSIST_CAPABILITY_PROXY_ENABLED) <> 0 then AppendCapability('proxy-enabled');
  if (ACapabilities and LETSASSIST_CAPABILITY_SCREEN_RESOLUTION)<>0 then AppendCapability('screen-resolution');
  if (ACapabilities and LETSASSIST_CAPABILITY_VIDEO_CODEC_SELECTION)<>0 then AppendCapability('video-codec-selection');
  if (ACapabilities and LETSASSIST_CAPABILITY_VIDEO_PREFER_H264)<>0 then AppendCapability('prefer-h264');
  if (ACapabilities and LETSASSIST_CAPABILITY_H264_HARDWARE)<>0 then AppendCapability('h264-hardware');
  if (ACapabilities and LETSASSIST_CAPABILITY_H264_SOFTWARE)<>0 then AppendCapability('h264-software');
  if (ACapabilities and LETSASSIST_CAPABILITY_HEVC_HARDWARE)<>0 then AppendCapability('hevc-hardware');
  if (ACapabilities and LETSASSIST_CAPABILITY_HEVC_SOFTWARE)<>0 then AppendCapability('hevc-software');
  UnknownCapabilities := ACapabilities and not LETSASSIST_KNOWN_CAPABILITIES;
  if (ACapabilities and LETSASSIST_CAPABILITY_CURSOR_IMAGES)<>0 then AppendCapability('cursor-images');
  if UnknownCapabilities <> 0 then
    AppendCapability('unknown=0x' + IntToHex(UnknownCapabilities, 16));
  if Result = '' then
    Result := 'none';
end;

end.
