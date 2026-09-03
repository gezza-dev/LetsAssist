unit LetsAssistInputProtocol;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistRemoteInputIntf,
  SysUtils;

const
  INPUT_WIRE_MESSAGE_SIZE = 32;
  INPUT_WIRE_VERSION = 1;
  INPUT_WHEEL_DELTA_LIMIT = 12000;

type
  EInputWireProtocol = class(Exception);

  TInputSequenceValidator = class
  private
    FExpectedSequence: QWord;
  public
    procedure Accept(const AEvent: TRemoteInputEvent);
    function ExpectedSequence: QWord;
    procedure Reset;
  end;

procedure ValidateRemoteInputEvent(const AEvent: TRemoteInputEvent);
function DecodeRemoteInputEvent(const AData: TBytes): TRemoteInputEvent;
function EncodeRemoteInputEvent(const AEvent: TRemoteInputEvent): TBytes;

implementation

const
  INPUT_MAGIC_0 = Ord('L');
  INPUT_MAGIC_1 = Ord('A');
  INPUT_MAGIC_2 = Ord('I');
  INPUT_MAGIC_3 = Ord('1');

function ReadUInt16BigEndian(const AData: TBytes; AOffset: SizeInt): Word;
begin
  Result := (Word(AData[AOffset]) shl 8) or Word(AData[AOffset + 1]);
end;

function ReadUInt32BigEndian(const AData: TBytes; AOffset: SizeInt): Cardinal;
begin
  Result := (Cardinal(AData[AOffset]) shl 24) or
    (Cardinal(AData[AOffset + 1]) shl 16) or
    (Cardinal(AData[AOffset + 2]) shl 8) or Cardinal(AData[AOffset + 3]);
end;

function ReadUInt64BigEndian(const AData: TBytes; AOffset: SizeInt): QWord;
var
  Index: Integer;
begin
  Result := 0;
  for Index := 0 to 7 do
    Result := (Result shl 8) or QWord(AData[AOffset + Index]);
end;

procedure WriteUInt16BigEndian(var AData: TBytes; AOffset: SizeInt;
  AValue: Word);
begin
  AData[AOffset] := Byte(AValue shr 8);
  AData[AOffset + 1] := Byte(AValue);
end;

procedure WriteUInt32BigEndian(var AData: TBytes; AOffset: SizeInt;
  AValue: Cardinal);
begin
  AData[AOffset] := Byte(AValue shr 24);
  AData[AOffset + 1] := Byte(AValue shr 16);
  AData[AOffset + 2] := Byte(AValue shr 8);
  AData[AOffset + 3] := Byte(AValue);
end;

procedure WriteUInt64BigEndian(var AData: TBytes; AOffset: SizeInt;
  AValue: QWord);
var
  Index: Integer;
begin
  for Index := 7 downto 0 do
  begin
    AData[AOffset + Index] := Byte(AValue);
    AValue := AValue shr 8;
  end;
end;

procedure RequireUnusedFields(const AEvent: TRemoteInputEvent;
  AAllowCoordinates, AAllowWheel, AAllowKey, AAllowText: Boolean);
begin
  if not AAllowCoordinates and
    ((AEvent.NormalizedX <> 0) or (AEvent.NormalizedY <> 0)) then
    raise EInputWireProtocol.Create('Coordinates are invalid for this input event');
  if not AAllowWheel and (AEvent.WheelDelta <> 0) then
    raise EInputWireProtocol.Create('Wheel delta is invalid for this input event');
  if not AAllowKey and
    ((AEvent.HidUsagePage <> 0) or (AEvent.HidUsageId <> 0)) then
    raise EInputWireProtocol.Create('HID usage is invalid for this input event');
  if not AAllowText and (AEvent.CodePoint <> 0) then
    raise EInputWireProtocol.Create('Character is invalid for this input event');
end;

{ What may be typed on somebody else's machine.

  Everything arriving from the other end is checked, and a character is no
  exception: it comes from a keyboard this machine does not own and ends up in
  whatever window has focus. Refused here are the code points that are not
  characters at all - beyond the last one Unicode defines, and the surrogate
  halves, which are an artefact of UTF-16 and never a character in their own
  right - and the control range, because a keystroke that produced a control
  character did not produce text: it was a shortcut, and shortcuts travel as
  keys. }
procedure ValidateRemoteTextCodePoint(ACodePoint: Cardinal);
begin
  if ACodePoint > $10FFFF then
    raise EInputWireProtocol.Create('Character is beyond the Unicode range');
  if (ACodePoint >= $D800) and (ACodePoint <= $DFFF) then
    raise EInputWireProtocol.Create('Character is an unpaired surrogate');
  if (ACodePoint < $20) or (ACodePoint = $7F) then
    raise EInputWireProtocol.Create('Character is a control code, not text');
end;

procedure ValidateRemoteInputEvent(const AEvent: TRemoteInputEvent);
begin
  case AEvent.Kind of
    riekPointerMove:
      begin
        if (AEvent.Action <> riaNone) or (AEvent.Button <> rpbNone) then
          raise EInputWireProtocol.Create('Pointer move action fields must be empty');
        RequireUnusedFields(AEvent, True, False, False, False);
      end;
    riekPointerButton:
      begin
        if not (AEvent.Action in [riaPress, riaRelease]) then
          raise EInputWireProtocol.Create('Pointer button action is invalid');
        if not (AEvent.Button in [rpbLeft, rpbRight, rpbMiddle,
          rpbBack, rpbForward]) then
          raise EInputWireProtocol.Create('Pointer button is invalid');
        RequireUnusedFields(AEvent, False, False, False, False);
      end;
    riekPointerWheel:
      begin
        if (AEvent.Action <> riaNone) or (AEvent.Button <> rpbNone) then
          raise EInputWireProtocol.Create('Pointer wheel action fields must be empty');
        if (AEvent.WheelDelta = 0) or
          (Int64(AEvent.WheelDelta) < -INPUT_WHEEL_DELTA_LIMIT) or
          (Int64(AEvent.WheelDelta) > INPUT_WHEEL_DELTA_LIMIT) then
          raise EInputWireProtocol.Create('Pointer wheel delta is invalid');
        RequireUnusedFields(AEvent, False, True, False, False);
      end;
    riekKey:
      begin
        if not (AEvent.Action in [riaPress, riaRelease]) then
          raise EInputWireProtocol.Create('Key action is invalid');
        if AEvent.Button <> rpbNone then
          raise EInputWireProtocol.Create('Key button field must be empty');
        if (AEvent.HidUsagePage = 0) or (AEvent.HidUsageId = 0) then
          raise EInputWireProtocol.Create('Key HID usage is invalid');
        RequireUnusedFields(AEvent, False, False, True, False);
      end;
    riekText:
      begin
        { A character is atomic: it was neither pressed nor released, it was
          typed. }
        if AEvent.Action <> riaNone then
          raise EInputWireProtocol.Create('Text action field must be empty');
        if AEvent.Button <> rpbNone then
          raise EInputWireProtocol.Create('Text button field must be empty');
        ValidateRemoteTextCodePoint(AEvent.CodePoint);
        RequireUnusedFields(AEvent, False, False, False, True);
      end;
  else
    raise EInputWireProtocol.Create('Unknown remote input event kind');
  end;
end;

function EncodeRemoteInputEvent(const AEvent: TRemoteInputEvent): TBytes;
begin
  Result := nil;
  ValidateRemoteInputEvent(AEvent);
  SetLength(Result, INPUT_WIRE_MESSAGE_SIZE);
  Result[0] := INPUT_MAGIC_0;
  Result[1] := INPUT_MAGIC_1;
  Result[2] := INPUT_MAGIC_2;
  Result[3] := INPUT_MAGIC_3;
  Result[4] := INPUT_WIRE_VERSION;
  Result[5] := Byte(AEvent.Kind);
  Result[6] := Byte(AEvent.Action);
  Result[7] := Byte(AEvent.Button);
  WriteUInt64BigEndian(Result, 8, AEvent.Sequence);
  WriteUInt16BigEndian(Result, 16, AEvent.NormalizedX);
  WriteUInt16BigEndian(Result, 18, AEvent.NormalizedY);
  WriteUInt32BigEndian(Result, 20, Cardinal(AEvent.WheelDelta));
  WriteUInt16BigEndian(Result, 24, AEvent.HidUsagePage);
  WriteUInt16BigEndian(Result, 26, AEvent.HidUsageId);
  { The four bytes that were reserved and checked as zero. A code point fits
    in them exactly, so carrying a character costs no more room on the wire
    and no change to the size of a message. }
  WriteUInt32BigEndian(Result, 28, AEvent.CodePoint);
end;

function DecodeRemoteInputEvent(const AData: TBytes): TRemoteInputEvent;
var
  Index: Integer;
begin
  Result := Default(TRemoteInputEvent);
  if Length(AData) <> INPUT_WIRE_MESSAGE_SIZE then
    raise EInputWireProtocol.Create('Remote input message has an invalid size');
  if (AData[0] <> INPUT_MAGIC_0) or (AData[1] <> INPUT_MAGIC_1) or
    (AData[2] <> INPUT_MAGIC_2) or (AData[3] <> INPUT_MAGIC_3) then
    raise EInputWireProtocol.Create('Invalid remote input wire magic');
  if AData[4] <> INPUT_WIRE_VERSION then
    raise EInputWireProtocol.CreateFmt('Unsupported remote input wire version: %d',
      [AData[4]]);
  if (AData[5] < Byte(Low(TRemoteInputEventKind))) or
    (AData[5] > Byte(High(TRemoteInputEventKind))) then
    raise EInputWireProtocol.Create('Invalid remote input event kind');
  if AData[6] > Byte(High(TRemoteInputAction)) then
    raise EInputWireProtocol.Create('Invalid remote input action');
  if AData[7] > Byte(High(TRemotePointerButton)) then
    raise EInputWireProtocol.Create('Invalid remote pointer button');
  { Still reserved for every kind that is not a character, and still checked.
    A field unused by a kind has to be empty for that kind, or the same four
    bytes would carry two meanings and a decoder could not tell which. }
  if TRemoteInputEventKind(AData[5]) <> riekText then
    for Index := 28 to 31 do
      if AData[Index] <> 0 then
        raise EInputWireProtocol.Create(
          'Remote input reserved bytes must be zero');
  Result.Kind := TRemoteInputEventKind(AData[5]);
  Result.Action := TRemoteInputAction(AData[6]);
  Result.Button := TRemotePointerButton(AData[7]);
  Result.Sequence := ReadUInt64BigEndian(AData, 8);
  Result.NormalizedX := ReadUInt16BigEndian(AData, 16);
  Result.NormalizedY := ReadUInt16BigEndian(AData, 18);
  Result.WheelDelta := LongInt(ReadUInt32BigEndian(AData, 20));
  Result.HidUsagePage := ReadUInt16BigEndian(AData, 24);
  Result.HidUsageId := ReadUInt16BigEndian(AData, 26);
  Result.CodePoint := ReadUInt32BigEndian(AData, 28);
  ValidateRemoteInputEvent(Result);
end;

procedure TInputSequenceValidator.Accept(const AEvent: TRemoteInputEvent);
begin
  ValidateRemoteInputEvent(AEvent);
  if AEvent.Sequence <> FExpectedSequence then
    raise EInputWireProtocol.CreateFmt(
      'Unexpected remote input sequence: expected %d, received %d',
      [FExpectedSequence, AEvent.Sequence]);
  Inc(FExpectedSequence);
end;

function TInputSequenceValidator.ExpectedSequence: QWord;
begin
  Result := FExpectedSequence;
end;

procedure TInputSequenceValidator.Reset;
begin
  FExpectedSequence := 0;
end;

end.
