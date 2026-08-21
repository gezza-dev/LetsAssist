unit LetsAssistCursorProtocol;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  REMOTE_CURSOR_WIRE_VERSION = 1;
  REMOTE_CURSOR_WIRE_SIZE = 8;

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
  end;

function EncodeRemoteCursorState(const AState: TRemoteCursorState): TBytes;
function DecodeRemoteCursorState(const AData: TBytes): TRemoteCursorState;
function RemoteCursorStatesEqual(const ALeft,
  ARight: TRemoteCursorState): Boolean;

implementation

function EncodeRemoteCursorState(const AState: TRemoteCursorState): TBytes;
begin
  Result := nil;
  SetLength(Result, REMOTE_CURSOR_WIRE_SIZE);
  Result[0] := REMOTE_CURSOR_WIRE_VERSION;
  if AState.Visible then
    Result[1] := 1
  else
    Result[1] := 0;
  Result[2] := Ord(AState.Shape);
  Result[3] := 0;
  Result[4] := Byte(AState.NormalizedX shr 8);
  Result[5] := Byte(AState.NormalizedX);
  Result[6] := Byte(AState.NormalizedY shr 8);
  Result[7] := Byte(AState.NormalizedY);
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
  Result.NormalizedX := (Word(AData[4]) shl 8) or AData[5];
  Result.NormalizedY := (Word(AData[6]) shl 8) or AData[7];
end;

function RemoteCursorStatesEqual(const ALeft,
  ARight: TRemoteCursorState): Boolean;
begin
  Result := (ALeft.Visible = ARight.Visible) and
    (ALeft.NormalizedX = ARight.NormalizedX) and
    (ALeft.NormalizedY = ARight.NormalizedY) and
    (ALeft.Shape = ARight.Shape);
end;

end.
