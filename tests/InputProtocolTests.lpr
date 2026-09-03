program InputProtocolTests;

{$mode objfpc}{$H+}

uses
  LetsAssistInputProtocol,
  LetsAssistRemoteInputIntf,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure ExpectRejected(const AData: TBytes; const AReason: string);
var
  Rejected: Boolean;
begin
  Rejected := False;
  try
    DecodeRemoteInputEvent(AData);
  except
    on E: EInputWireProtocol do
      Rejected := True;
  end;
  Check(Rejected, AReason);
end;

procedure TestKnownVector;
const
  EXPECTED_HEX =
    '4C4149310101000001020304050607081234ABCD000000000000000000000000';
var
  Data: TBytes;
  Event: TRemoteInputEvent;
  Hex: string;
  Index: Integer;
begin
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerMove;
  Event.Sequence := $0102030405060708;
  Event.NormalizedX := $1234;
  Event.NormalizedY := $ABCD;
  Data := EncodeRemoteInputEvent(Event);
  Hex := '';
  for Index := 0 to High(Data) do
    Hex := Hex + IntToHex(Data[Index], 2);
  Check(Hex = EXPECTED_HEX, 'Remote input known vector mismatch');
end;

procedure TestRoundTrips;
var
  Data: TBytes;
  Decoded: TRemoteInputEvent;
  Event: TRemoteInputEvent;
begin
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerButton;
  Event.Action := riaPress;
  Event.Button := rpbRight;
  Event.Sequence := 1;
  Data := EncodeRemoteInputEvent(Event);
  Decoded := DecodeRemoteInputEvent(Data);
  Check((Decoded.Kind = Event.Kind) and (Decoded.Action = Event.Action) and
    (Decoded.Button = Event.Button) and (Decoded.Sequence = Event.Sequence),
    'Pointer button round trip failed');

  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerWheel;
  Event.Sequence := 2;
  Event.WheelDelta := -120;
  Data := EncodeRemoteInputEvent(Event);
  Decoded := DecodeRemoteInputEvent(Data);
  Check(Decoded.WheelDelta = -120, 'Pointer wheel round trip failed');

  Event := Default(TRemoteInputEvent);
  Event.Kind := riekKey;
  Event.Action := riaRelease;
  Event.Sequence := 3;
  Event.HidUsagePage := 7;
  Event.HidUsageId := 4;
  Data := EncodeRemoteInputEvent(Event);
  Decoded := DecodeRemoteInputEvent(Data);
  Check((Decoded.HidUsagePage = 7) and (Decoded.HidUsageId = 4) and
    (Decoded.Action = riaRelease), 'Key round trip failed');
end;

procedure TestMalformedInput;
var
  Data: TBytes;
  Event: TRemoteInputEvent;
begin
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerMove;
  Data := EncodeRemoteInputEvent(Event);
  Data[0] := Ord('B');
  ExpectRejected(Data, 'Invalid magic was accepted');

  Data := EncodeRemoteInputEvent(Event);
  Data[4] := 2;
  ExpectRejected(Data, 'Unsupported version was accepted');

  Data := EncodeRemoteInputEvent(Event);
  Data[31] := 1;
  ExpectRejected(Data, 'Non-zero reserved byte was accepted');

  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerWheel;
  Event.WheelDelta := 0;
  try
    Data := EncodeRemoteInputEvent(Event);
    Check(False, 'Zero wheel delta was accepted');
  except
    on E: EInputWireProtocol do
      ;
  end;
end;

procedure TestSequence;
var
  Event: TRemoteInputEvent;
  Rejected: Boolean;
  Validator: TInputSequenceValidator;
begin
  Validator := TInputSequenceValidator.Create;
  try
    Event := Default(TRemoteInputEvent);
    Event.Kind := riekPointerMove;
    Validator.Accept(Event);
    Event.Sequence := 2;
    Rejected := False;
    try
      Validator.Accept(Event);
    except
      on E: EInputWireProtocol do
        Rejected := True;
    end;
    Check(Rejected, 'Out-of-order remote input was accepted');
    Check(Validator.ExpectedSequence = 1,
      'Rejected remote input advanced the sequence');
  finally
    Validator.Free;
  end;
end;

{ A character on the wire.

  It rides the four bytes that used to be reserved, so the message is the same
  size it always was - and those bytes must still be empty for every other
  kind, or one field would carry two meanings and a decoder could not tell
  which it was reading.

  What is refused matters as much as what is carried. A character arrives from
  a keyboard this machine does not own and is typed into whatever window has
  focus, so the code points that are not characters are turned away: past the
  end of Unicode, the surrogate halves that mean nothing alone, and the
  control range - because a keystroke that produced a control code was a
  shortcut, and shortcuts travel as keys. }
procedure TestText;
var
  Decoded: TRemoteInputEvent;
  Encoded: TBytes;
  Event: TRemoteInputEvent;
  Rejected: Boolean;

  procedure CheckRefused(ACodePoint: Cardinal; const AWhat: string);
  var
    Refused: TRemoteInputEvent;
  begin
    Refused := Default(TRemoteInputEvent);
    Refused.Kind := riekText;
    Refused.CodePoint := ACodePoint;
    Rejected := False;
    try
      EncodeRemoteInputEvent(Refused);
    except
      on E: EInputWireProtocol do Rejected := True;
    end;
    Check(Rejected, AWhat + ' was accepted as text');
  end;

  procedure CheckCarried(ACodePoint: Cardinal; const AWhat: string);
  var
    Carried: TRemoteInputEvent;
    Back: TRemoteInputEvent;
  begin
    Carried := Default(TRemoteInputEvent);
    Carried.Kind := riekText;
    Carried.Sequence := 7;
    Carried.CodePoint := ACodePoint;
    Back := DecodeRemoteInputEvent(EncodeRemoteInputEvent(Carried));
    Check((Back.Kind = riekText) and (Back.CodePoint = ACodePoint) and
      (Back.Sequence = 7) and (Back.Action = riaNone),
      AWhat + ' did not survive the wire');
  end;

begin
  { The characters the whole change exists for. }
  CheckCarried(Ord('a'), 'A plain letter');
  CheckCarried($E0, 'An a with a grave accent');
  CheckCarried($E8, 'An e with a grave accent');
  CheckCarried($20AC, 'The euro sign');
  CheckCarried($40, 'The at sign');
  { And one beyond the basic plane, which the injecting half splits into a
    surrogate pair - the wire carries the code point whole. }
  CheckCarried($1F600, 'A character beyond the basic plane');
  CheckCarried($10FFFF, 'The last code point Unicode defines');

  CheckRefused($110000, 'A code point past the end of Unicode');
  CheckRefused($D800, 'A high surrogate on its own');
  CheckRefused($DFFF, 'A low surrogate on its own');
  CheckRefused($03, 'A control code');
  CheckRefused($7F, 'The delete control code');
  CheckRefused(0, 'An empty character');

  { A character is atomic: it was typed, not pressed. }
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekText;
  Event.CodePoint := Ord('a');
  Event.Action := riaPress;
  Rejected := False;
  try
    EncodeRemoteInputEvent(Event);
  except
    on E: EInputWireProtocol do Rejected := True;
  end;
  Check(Rejected, 'Text with a press action was accepted');

  { The reserved bytes stay reserved for every other kind. A key event with
    a character in it is two things at once and is refused. }
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekKey;
  Event.Action := riaPress;
  Event.HidUsagePage := 7;
  Event.HidUsageId := 4;
  Event.CodePoint := Ord('a');
  Rejected := False;
  try
    EncodeRemoteInputEvent(Event);
  except
    on E: EInputWireProtocol do Rejected := True;
  end;
  Check(Rejected, 'A key event carrying a character was accepted');

  { And a decoder must refuse those bytes when they are not empty on a kind
    that does not use them - the check that was there before this field
    existed, and has to keep working. }
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekKey;
  Event.Action := riaPress;
  Event.HidUsagePage := 7;
  Event.HidUsageId := 4;
  Encoded := EncodeRemoteInputEvent(Event);
  Encoded[31] := 1;
  Rejected := False;
  try
    Decoded := DecodeRemoteInputEvent(Encoded);
  except
    on E: EInputWireProtocol do Rejected := True;
  end;
  Check(Rejected, 'A key event with dirty reserved bytes was decoded');

  { The size is the point of using the reserved bytes at all. }
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekText;
  Event.CodePoint := $1F600;
  Check(Length(EncodeRemoteInputEvent(Event)) = INPUT_WIRE_MESSAGE_SIZE,
    'Carrying a character changed the size of a message');
  WriteLn('Text on the wire: OK');
end;

begin
  try
    TestKnownVector;
    TestRoundTrips;
    TestMalformedInput;
    TestSequence;
    TestText;
    WriteLn('LetsAssist remote input protocol tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
