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

begin
  try
    TestKnownVector;
    TestRoundTrips;
    TestMalformedInput;
    TestSequence;
    WriteLn('LetsAssist remote input protocol tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
