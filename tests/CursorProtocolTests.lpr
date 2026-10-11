program CursorProtocolTests;

{$mode objfpc}{$H+}

uses
  LetsAssistCursorProtocol,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure CheckRejected(const AData: TBytes);
var
  Rejected: Boolean;
begin
  Rejected := False;
  try
    DecodeRemoteCursorState(AData);
  except
    on E: ERemoteCursorProtocol do
      Rejected := True;
  end;
  Check(Rejected, 'Invalid remote cursor payload was accepted');
end;

var
  Data: TBytes;
  Decoded: TRemoteCursorState;
  State: TRemoteCursorState;
  Previous,Reference:TRemoteCursorState;
  Rejected:Boolean;
begin
  State := Default(TRemoteCursorState);
  State.Visible := True;
  State.NormalizedX := $1234;
  State.NormalizedY := $ABCD;
  State.Shape := rcsIBeam;
  State.Width := 32;
  State.Height := 32;
  State.HotspotX := 15;
  State.HotspotY := 16;
  Data := EncodeRemoteCursorState(State);
  Decoded := DecodeRemoteCursorState(Data);
  Check(RemoteCursorStatesEqual(State, Decoded),
    'Remote cursor round trip failed');
  Data[0] := REMOTE_CURSOR_WIRE_VERSION + 1;
  CheckRejected(Data);
  { Actual assisted artwork is independent of the semantic fallback. }
  State.ImageWidth:=2;State.ImageHeight:=2;State.ImageHotspotX:=1;
  SetLength(State.ImagePixels,16);State.ImagePixels[2]:=255;State.ImagePixels[3]:=255;
  State.ImagePixels[5]:=100;State.ImagePixels[7]:=128;
  State.ImageID:=CursorImageFingerprint(State);
  Data:=EncodeRemoteCursorImageState(State,True);
  Previous:=DecodeRemoteCursorState(Data);
  Check(RemoteCursorStatesEqual(State,Previous) and
    CompareMem(@State.ImagePixels[0],@Previous.ImagePixels[0],16),'Cursor artwork round trip failed');
  Data[High(Data)]:=Data[High(Data)] xor 1;CheckRejected(Data);
  Inc(State.NormalizedX);
  Data:=EncodeRemoteCursorImageState(State,False);
  Check(Length(Data)=REMOTE_CURSOR_IMAGE_HEADER,'Movement resent the cursor bitmap');
  Reference:=DecodeRemoteCursorState(Data);ResolveRemoteCursorImage(Reference,Previous);
  Check(RemoteCursorStatesEqual(State,Reference) and (Length(Reference.ImagePixels)=16),
    'Position reference lost cursor artwork');
  Reference:=DecodeRemoteCursorState(Data);Inc(Previous.ImageID);Rejected:=False;
  try ResolveRemoteCursorImage(Reference,Previous);except on E:ERemoteCursorProtocol do Rejected:=True;end;
  Check(Rejected,'Unknown cursor reference accepted');
  Data[24]:=255;CheckRejected(Data);
  Data:=EncodeRemoteCursorState(State);
  Check((Length(Data)=16) and (DecodeRemoteCursorState(Data).ImageID=0),
    'Legacy peers received an image extension');
  Data := EncodeRemoteCursorState(State);
  Data[1] := $80;
  CheckRejected(Data);
  Data := EncodeRemoteCursorState(State);
  Data[2] := $FF;
  CheckRejected(Data);
  Data := EncodeRemoteCursorState(State);
  Data[8] := 0;
  Data[9] := 0;
  CheckRejected(Data);
  Data := EncodeRemoteCursorState(State);
  Data[12] := 0;
  Data[13] := 32;
  CheckRejected(Data);
  SetLength(Data, REMOTE_CURSOR_WIRE_SIZE - 1);
  CheckRejected(Data);
  WriteLn('LetsAssist remote cursor protocol tests: OK');
end.
