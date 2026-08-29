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
