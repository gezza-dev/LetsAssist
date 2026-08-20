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

function BuildAuthenticationContext(ARole: TAuthenticationRole;
  const ALocalName, APeerName: UTF8String; const ALocalNonce,
  APeerNonce, AChannelBinding: TBytes;
  ALocalCapabilities, APeerCapabilities: QWord;
  AProtocolMajor, AProtocolMinor,
  AProtocolPatch: Byte): TBytes;
function OpaqueServerIdentityBytes: TBytes;

implementation

const
  AUTH_CONTEXT_PREFIX: UTF8String = 'LetsAssist OPAQUE transcript v3';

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
  AProtocolMajor, AProtocolMinor,
  AProtocolPatch: Byte): TBytes;
var
  AssistantName: UTF8String;
  AssistantNonce: TBytes;
  AssistantCapabilities: QWord;
  Prefix: TBytes;
  ReceiverName: UTF8String;
  ReceiverNonce: TBytes;
  ReceiverCapabilities: QWord;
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
    AssistantName := APeerName;
    AssistantNonce := APeerNonce;
    AssistantCapabilities := APeerCapabilities;
  end
  else
  begin
    ReceiverName := APeerName;
    ReceiverNonce := APeerNonce;
    ReceiverCapabilities := APeerCapabilities;
    AssistantName := ALocalName;
    AssistantNonce := ALocalNonce;
    AssistantCapabilities := ALocalCapabilities;
  end;

  SetLength(Prefix, Length(AUTH_CONTEXT_PREFIX));
  Move(AUTH_CONTEXT_PREFIX[1], Prefix[0], Length(AUTH_CONTEXT_PREFIX));
  AppendBytes(Result, Prefix);
  AppendByte(Result, 0);
  AppendByte(Result, AProtocolMajor);
  AppendByte(Result, AProtocolMinor);
  AppendByte(Result, AProtocolPatch);
  AppendBytes(Result, AChannelBinding);
  AppendByte(Result, Ord(arReceiver));
  AppendText(Result, ReceiverName);
  AppendBytes(Result, ReceiverNonce);
  AppendUInt64(Result, ReceiverCapabilities);
  AppendByte(Result, Ord(arAssistant));
  AppendText(Result, AssistantName);
  AppendBytes(Result, AssistantNonce);
  AppendUInt64(Result, AssistantCapabilities);
end;

function OpaqueServerIdentityBytes: TBytes;
begin
  Result := nil;
  SetLength(Result, Length(LETSASSIST_OPAQUE_SERVER_IDENTITY));
  Move(LETSASSIST_OPAQUE_SERVER_IDENTITY[1], Result[0], Length(Result));
end;

end.
