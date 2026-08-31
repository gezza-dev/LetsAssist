unit LetsAssistAuthContext;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  LETSASSIST_AUTH_CONTEXT_NONCE_SIZE = 32;
  LETSASSIST_AUTH_CHANNEL_BINDING_SIZE = 32;
  LETSASSIST_OPAQUE_SERVER_IDENTITY = 'LetsAssist OPAQUE receiver v1';

type
  TAuthenticationRole = (
    arReceiver,
    arAssistant
  );

{ Both peers must derive an identical transcript. Once versions are allowed to
  differ, binding a single version is wrong: each side would bind its own build
  and the two transcripts would diverge, failing authentication instead of the
  version check. Both versions are therefore bound, in the same canonical role
  order already used for names, nonces and capabilities, which also keeps a
  peer from misreporting its version to either side. }
function BuildAuthenticationContext(ARole: TAuthenticationRole;
  const ALocalName, APeerName: UTF8String; const ALocalNonce,
  APeerNonce, AChannelBinding: TBytes;
  ALocalCapabilities, APeerCapabilities: QWord;
  ALocalMajor, ALocalMinor, ALocalPatch: Byte;
  APeerMajor, APeerMinor, APeerPatch: Byte): TBytes;
function OpaqueServerIdentityBytes: TBytes;

{ What stands in for the channel binding where there is no channel to bind to.

  The admission exchange runs over the rendezvous relay, whose TLS ends at the
  service carrying the envelopes - the very party the end-to-end exchange is
  there to keep out. Binding to that would bind to the wrong thing, and would
  read as though the transcript were tied to the peer when it is not.

  So a fixed label takes the place of the exporter, and says in the transcript
  itself which kind of exchange this was. It is what keeps an admission
  transcript from ever equalling a session transcript, which matters because
  the same password answers both: no TLS exporter is these thirty-two bytes of
  plain English. }
function AdmissionChannelBinding: TBytes;

implementation

const
  AUTH_CONTEXT_PREFIX: UTF8String = 'LetsAssist OPAQUE transcript v4';

procedure AppendByte(var AResult: TBytes; AValue: Byte);
var
  Offset: SizeInt;
begin
  Offset := Length(AResult);
  SetLength(AResult, Offset + 1);
  AResult[Offset] := AValue;
end;

procedure AppendUInt64(var AResult: TBytes; AValue: QWord);
var
  Index: Integer;
begin
  for Index := 7 downto 0 do
    AppendByte(AResult, Byte(AValue shr (Index * 8)));
end;

procedure AppendBytes(var AResult: TBytes; const AValue: TBytes);
var
  Offset: SizeInt;
begin
  if Length(AValue) = 0 then
    Exit;
  Offset := Length(AResult);
  SetLength(AResult, Offset + Length(AValue));
  Move(AValue[0], AResult[Offset], Length(AValue));
end;

procedure AppendText(var AResult: TBytes; const AValue: UTF8String);
var
  Bytes: TBytes;
begin
  if (Length(AValue) = 0) or (Length(AValue) > 255) then
    raise EArgumentException.Create('Authentication peer name length is invalid');
  SetLength(Bytes, Length(AValue));
  Move(AValue[1], Bytes[0], Length(AValue));
  AppendByte(AResult, Length(Bytes));
  AppendBytes(AResult, Bytes);
end;

function BuildAuthenticationContext(ARole: TAuthenticationRole;
  const ALocalName, APeerName: UTF8String; const ALocalNonce,
  APeerNonce, AChannelBinding: TBytes;
  ALocalCapabilities, APeerCapabilities: QWord;
  ALocalMajor, ALocalMinor, ALocalPatch: Byte;
  APeerMajor, APeerMinor, APeerPatch: Byte): TBytes;
var
  AssistantName: UTF8String;
  AssistantNonce: TBytes;
  AssistantCapabilities: QWord;
  AssistantMajor, AssistantMinor, AssistantPatch: Byte;
  Prefix: TBytes;
  ReceiverName: UTF8String;
  ReceiverNonce: TBytes;
  ReceiverCapabilities: QWord;
  ReceiverMajor, ReceiverMinor, ReceiverPatch: Byte;
begin
  Result := nil;
  if (Length(ALocalNonce) <> LETSASSIST_AUTH_CONTEXT_NONCE_SIZE) or
    (Length(APeerNonce) <> LETSASSIST_AUTH_CONTEXT_NONCE_SIZE) then
    raise EArgumentException.Create('Authentication nonce length is invalid');
  if Length(AChannelBinding) <> LETSASSIST_AUTH_CHANNEL_BINDING_SIZE then
    raise EArgumentException.Create(
      'Authentication channel binding length is invalid');

  if ARole = arReceiver then
  begin
    ReceiverName := ALocalName;
    ReceiverNonce := ALocalNonce;
    ReceiverCapabilities := ALocalCapabilities;
    ReceiverMajor := ALocalMajor;
    ReceiverMinor := ALocalMinor;
    ReceiverPatch := ALocalPatch;
    AssistantName := APeerName;
    AssistantNonce := APeerNonce;
    AssistantCapabilities := APeerCapabilities;
    AssistantMajor := APeerMajor;
    AssistantMinor := APeerMinor;
    AssistantPatch := APeerPatch;
  end
  else
  begin
    ReceiverName := APeerName;
    ReceiverNonce := APeerNonce;
    ReceiverCapabilities := APeerCapabilities;
    ReceiverMajor := APeerMajor;
    ReceiverMinor := APeerMinor;
    ReceiverPatch := APeerPatch;
    AssistantName := ALocalName;
    AssistantNonce := ALocalNonce;
    AssistantCapabilities := ALocalCapabilities;
    AssistantMajor := ALocalMajor;
    AssistantMinor := ALocalMinor;
    AssistantPatch := ALocalPatch;
  end;

  SetLength(Prefix, Length(AUTH_CONTEXT_PREFIX));
  Move(AUTH_CONTEXT_PREFIX[1], Prefix[0], Length(AUTH_CONTEXT_PREFIX));
  AppendBytes(Result, Prefix);
  AppendByte(Result, 0);
  AppendBytes(Result, AChannelBinding);
  AppendByte(Result, Ord(arReceiver));
  AppendText(Result, ReceiverName);
  AppendBytes(Result, ReceiverNonce);
  AppendUInt64(Result, ReceiverCapabilities);
  AppendByte(Result, ReceiverMajor);
  AppendByte(Result, ReceiverMinor);
  AppendByte(Result, ReceiverPatch);
  AppendByte(Result, Ord(arAssistant));
  AppendText(Result, AssistantName);
  AppendBytes(Result, AssistantNonce);
  AppendUInt64(Result, AssistantCapabilities);
  AppendByte(Result, AssistantMajor);
  AppendByte(Result, AssistantMinor);
  AppendByte(Result, AssistantPatch);
end;

function AdmissionChannelBinding: TBytes;
const
  { Exactly the size of the exporter it replaces. }
  LABEL_TEXT: UTF8String = 'LetsAssist admission: no channel';
begin
  Result := nil;
  SetLength(Result, Length(LABEL_TEXT));
  Move(LABEL_TEXT[1], Result[0], Length(LABEL_TEXT));
end;

function OpaqueServerIdentityBytes: TBytes;
begin
  Result := nil;
  SetLength(Result, Length(LETSASSIST_OPAQUE_SERVER_IDENTITY));
  Move(LETSASSIST_OPAQUE_SERVER_IDENTITY[1], Result[0], Length(Result));
end;

end.
