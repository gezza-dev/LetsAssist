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
  Data := EncodeRemoteCursorState(State);
  Decoded := DecodeRemoteCursorState(Data);
  Check(RemoteCursorStatesEqual(State, Decoded),
    'Remote cursor round trip failed');
  Data[0] := 2;
  CheckRejected(Data);
  Data := EncodeRemoteCursorState(State);
  Data[1] := $80;
  CheckRejected(Data);
  Data := EncodeRemoteCursorState(State);
  Data[2] := $FF;
  CheckRejected(Data);
  SetLength(Data, REMOTE_CURSOR_WIRE_SIZE - 1);
  CheckRejected(Data);
  WriteLn('LetsAssist remote cursor protocol tests: OK');
end.
