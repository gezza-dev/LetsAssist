unit LetsAssistCursorProtocol;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  REMOTE_CURSOR_WIRE_VERSION = 2;
  REMOTE_CURSOR_WIRE_SIZE = 16;
  REMOTE_CURSOR_MAX_DIMENSION = 512;
  REMOTE_CURSOR_IMAGE_VERSION = 3;
  REMOTE_CURSOR_IMAGE_HEADER = 32;
  REMOTE_CURSOR_MAX_IMAGE_DIMENSION = 96;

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
    { Original assisted cursor, straight-alpha BGRA. Sent once per image;
      subsequent position updates reference ImageID on the reliable stream. }
    ImageID: QWord;
    ImageWidth, ImageHeight, ImageHotspotX, ImageHotspotY: Word;
    ImagePixels: TBytes;
  end;

function EncodeRemoteCursorState(const AState: TRemoteCursorState): TBytes;
function EncodeRemoteCursorImageState(const AState: TRemoteCursorState;
  IncludeImage: Boolean): TBytes;
function CursorImageFingerprint(const State: TRemoteCursorState): QWord;
procedure ResolveRemoteCursorImage(var State:TRemoteCursorState;
  const Previous:TRemoteCursorState);
function DecodeRemoteCursorState(const AData: TBytes): TRemoteCursorState;
function RemoteCursorStatesEqual(const ALeft,
  ARight: TRemoteCursorState): Boolean;

implementation

function CursorImageFingerprint(const State: TRemoteCursorState): QWord;
var B:Byte;
begin
  if Length(State.ImagePixels)=0 then Exit(0);
  {$push}{$Q-}{$R-}
  Result:=QWord($CBF29CE484222325) xor State.ImageWidth xor
    (QWord(State.ImageHeight) shl 16) xor (QWord(State.ImageHotspotX) shl 32) xor
    (QWord(State.ImageHotspotY) shl 48);
  for B in State.ImagePixels do Result:=(Result xor B)*QWord($100000001B3);
  {$pop}
  if Result=0 then Result:=1;
end;

procedure ValidateCursorImage(const State:TRemoteCursorState; RequirePixels:Boolean);
begin
  if State.ImageID=0 then begin
    if (State.ImageWidth<>0) or (State.ImageHeight<>0) or
      (State.ImageHotspotX<>0) or (State.ImageHotspotY<>0) or
      (Length(State.ImagePixels)<>0) then
      raise ERemoteCursorProtocol.Create('Cursor image without identity');
    Exit;
  end;
  if (State.ImageWidth=0) or (State.ImageHeight=0) or
    (State.ImageWidth>REMOTE_CURSOR_MAX_IMAGE_DIMENSION) or
    (State.ImageHeight>REMOTE_CURSOR_MAX_IMAGE_DIMENSION) or
    (State.ImageHotspotX>=State.ImageWidth) or (State.ImageHotspotY>=State.ImageHeight) then
    raise ERemoteCursorProtocol.Create('Cursor image metrics are invalid');
  if (RequirePixels or (Length(State.ImagePixels)>0)) and
    (Length(State.ImagePixels)<>State.ImageWidth*State.ImageHeight*4) then
    raise ERemoteCursorProtocol.Create('Cursor image pixels are invalid');
end;

procedure ResolveRemoteCursorImage(var State:TRemoteCursorState;
  const Previous:TRemoteCursorState);
begin
  if (State.ImageID=0) or (Length(State.ImagePixels)>0) then Exit;
  if (State.ImageID<>Previous.ImageID) or (Length(Previous.ImagePixels)=0) or
    (State.ImageWidth<>Previous.ImageWidth) or (State.ImageHeight<>Previous.ImageHeight) or
    (State.ImageHotspotX<>Previous.ImageHotspotX) or (State.ImageHotspotY<>Previous.ImageHotspotY) then
    raise ERemoteCursorProtocol.Create('Cursor image reference is unavailable');
  State.ImagePixels:=Previous.ImagePixels;
end;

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
var I:Integer; ImageVersion:Boolean;
begin
  ImageVersion:=(Length(AData)>=REMOTE_CURSOR_IMAGE_HEADER) and
    (AData[0]=REMOTE_CURSOR_IMAGE_VERSION);
  if not ImageVersion and (Length(AData) <> REMOTE_CURSOR_WIRE_SIZE) then
    raise ERemoteCursorProtocol.Create('Remote cursor payload has an invalid size');
  if not ImageVersion and (AData[0] <> REMOTE_CURSOR_WIRE_VERSION) then
    raise ERemoteCursorProtocol.Create('Remote cursor version is unsupported');
  if (AData[1] and not Byte(1)) <> 0 then
    raise ERemoteCursorProtocol.Create('Remote cursor flags are invalid');
  if AData[2] > Ord(High(TRemoteCursorShape)) then
    raise ERemoteCursorProtocol.Create('Remote cursor shape is invalid');
  if AData[3] <> 0 then
    raise ERemoteCursorProtocol.Create('Remote cursor reserved byte is non-zero');
  Result:=Default(TRemoteCursorState);
  Result.Visible := (AData[1] and 1) <> 0;
  Result.Shape := TRemoteCursorShape(AData[2]);
  Result.NormalizedX := ReadWordBigEndian(AData, 4);
  Result.NormalizedY := ReadWordBigEndian(AData, 6);
  Result.Width := ReadWordBigEndian(AData, 8);
  Result.Height := ReadWordBigEndian(AData, 10);
  Result.HotspotX := ReadWordBigEndian(AData, 12);
  Result.HotspotY := ReadWordBigEndian(AData, 14);
  ValidateRemoteCursorMetrics(Result);
  if ImageVersion then begin
    for I:=16 to 23 do Result.ImageID:=(Result.ImageID shl 8) or AData[I];
    Result.ImageWidth:=ReadWordBigEndian(AData,24);
    Result.ImageHeight:=ReadWordBigEndian(AData,26);
    Result.ImageHotspotX:=ReadWordBigEndian(AData,28);
    Result.ImageHotspotY:=ReadWordBigEndian(AData,30);
    Result.ImagePixels:=Copy(AData,REMOTE_CURSOR_IMAGE_HEADER,Length(AData)-REMOTE_CURSOR_IMAGE_HEADER);
    ValidateCursorImage(Result,False);
    if Length(Result.ImagePixels)>0 then
      if CursorImageFingerprint(Result)<>Result.ImageID then
        raise ERemoteCursorProtocol.Create('Cursor image identity mismatch');
  end;
end;

function EncodeRemoteCursorImageState(const AState:TRemoteCursorState;
  IncludeImage:Boolean):TBytes;
var I,Count:Integer;Identity:QWord;
begin
  ValidateCursorImage(AState,IncludeImage);
  Result:=EncodeRemoteCursorState(AState);
  Count:=0;if IncludeImage then Count:=Length(AState.ImagePixels);
  SetLength(Result,REMOTE_CURSOR_IMAGE_HEADER+Count);
  Result[0]:=REMOTE_CURSOR_IMAGE_VERSION;
  Identity:=AState.ImageID;
  for I:=23 downto 16 do begin Result[I]:=Byte(Identity);Identity:=Identity shr 8;end;
  WriteWordBigEndian(Result,24,AState.ImageWidth);
  WriteWordBigEndian(Result,26,AState.ImageHeight);
  WriteWordBigEndian(Result,28,AState.ImageHotspotX);
  WriteWordBigEndian(Result,30,AState.ImageHotspotY);
  if Count>0 then Move(AState.ImagePixels[0],Result[REMOTE_CURSOR_IMAGE_HEADER],Count);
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
    (ALeft.HotspotY = ARight.HotspotY) and (ALeft.ImageID=ARight.ImageID);
end;

end.
