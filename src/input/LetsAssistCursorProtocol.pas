unit LetsAssistCursorProtocol;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  REMOTE_CURSOR_WIRE_VERSION = 2;
  REMOTE_CURSOR_WIRE_SIZE = 16;
  REMOTE_CURSOR_MAX_DIMENSION = 512;

type
  ERemoteCursorProtocol = class(Exception);

  TRemoteCursorShape = (
    rcsArrow = 0,
    rcsIBeam = 1,
    rcsWait = 2,
    rcsCross = 3,
    rcsUpArrow = 4,
    rcsSizeNWSE = 5,
    rcsSizeNESW = 6,
    rcsSizeWE = 7,
    rcsSizeNS = 8,
    rcsSizeAll = 9,
    rcsNo = 10,
    rcsHand = 11,
    rcsAppStarting = 12
  );

  TRemoteCursorState = record
    Visible: Boolean;
    NormalizedX: Word;
    NormalizedY: Word;
    Shape: TRemoteCursorShape;
    Width: Word;
    Height: Word;
    HotspotX: Word;
    HotspotY: Word;
  end;

function EncodeRemoteCursorState(const AState: TRemoteCursorState): TBytes;
function DecodeRemoteCursorState(const AData: TBytes): TRemoteCursorState;
function RemoteCursorStatesEqual(const ALeft,
  ARight: TRemoteCursorState): Boolean;

implementation

procedure WriteWordBigEndian(var AData: TBytes; AOffset: Integer;
  AValue: Word);
begin
  AData[AOffset] := Byte(AValue shr 8);
  AData[AOffset + 1] := Byte(AValue);
end;

function ReadWordBigEndian(const AData: TBytes; AOffset: Integer): Word;
begin
  Result := (Word(AData[AOffset]) shl 8) or AData[AOffset + 1];
end;

procedure ValidateRemoteCursorMetrics(const AState: TRemoteCursorState);
begin
  if (AState.Width = 0) or (AState.Height = 0) or
    (AState.Width > REMOTE_CURSOR_MAX_DIMENSION) or
    (AState.Height > REMOTE_CURSOR_MAX_DIMENSION) then
    raise ERemoteCursorProtocol.Create(
      'Remote cursor dimensions are invalid');
  if (AState.HotspotX >= AState.Width) or
    (AState.HotspotY >= AState.Height) then
    raise ERemoteCursorProtocol.Create('Remote cursor hotspot is invalid');
end;

function EncodeRemoteCursorState(const AState: TRemoteCursorState): TBytes;
begin
  ValidateRemoteCursorMetrics(AState);
  Result := nil;
  SetLength(Result, REMOTE_CURSOR_WIRE_SIZE);
  Result[0] := REMOTE_CURSOR_WIRE_VERSION;
  if AState.Visible then
    Result[1] := 1
  else
    Result[1] := 0;
  Result[2] := Ord(AState.Shape);
  Result[3] := 0;
  WriteWordBigEndian(Result, 4, AState.NormalizedX);
  WriteWordBigEndian(Result, 6, AState.NormalizedY);
  WriteWordBigEndian(Result, 8, AState.Width);
  WriteWordBigEndian(Result, 10, AState.Height);
  WriteWordBigEndian(Result, 12, AState.HotspotX);
  WriteWordBigEndian(Result, 14, AState.HotspotY);
end;

function DecodeRemoteCursorState(const AData: TBytes): TRemoteCursorState;
begin
  if Length(AData) <> REMOTE_CURSOR_WIRE_SIZE then
    raise ERemoteCursorProtocol.Create('Remote cursor payload has an invalid size');
  if AData[0] <> REMOTE_CURSOR_WIRE_VERSION then
    raise ERemoteCursorProtocol.Create('Remote cursor version is unsupported');
  if (AData[1] and not Byte(1)) <> 0 then
    raise ERemoteCursorProtocol.Create('Remote cursor flags are invalid');
  if AData[2] > Ord(High(TRemoteCursorShape)) then
    raise ERemoteCursorProtocol.Create('Remote cursor shape is invalid');
  if AData[3] <> 0 then
    raise ERemoteCursorProtocol.Create('Remote cursor reserved byte is non-zero');
  Result.Visible := (AData[1] and 1) <> 0;
  Result.Shape := TRemoteCursorShape(AData[2]);
  Result.NormalizedX := ReadWordBigEndian(AData, 4);
  Result.NormalizedY := ReadWordBigEndian(AData, 6);
  Result.Width := ReadWordBigEndian(AData, 8);
  Result.Height := ReadWordBigEndian(AData, 10);
  Result.HotspotX := ReadWordBigEndian(AData, 12);
  Result.HotspotY := ReadWordBigEndian(AData, 14);
  ValidateRemoteCursorMetrics(Result);
end;

function RemoteCursorStatesEqual(const ALeft,
  ARight: TRemoteCursorState): Boolean;
begin
  Result := (ALeft.Visible = ARight.Visible) and
    (ALeft.NormalizedX = ARight.NormalizedX) and
    (ALeft.NormalizedY = ARight.NormalizedY) and
    (ALeft.Shape = ARight.Shape) and
    (ALeft.Width = ARight.Width) and
    (ALeft.Height = ARight.Height) and
    (ALeft.HotspotX = ARight.HotspotX) and
    (ALeft.HotspotY = ARight.HotspotY);
end;

end.
