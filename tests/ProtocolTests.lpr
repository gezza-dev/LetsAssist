program ProtocolTests;

{$mode objfpc}{$H+}

uses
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
  finally
    Decoder.Free;
  end;
end;

begin
  try
    TestRoundTrip;
    TestMultipleFrames;
    TestInvalidMagic;
    TestAllMessages;
    WriteLn('LetsAssist protocol tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
