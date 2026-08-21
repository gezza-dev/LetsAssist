program WindowsCursorStateTests;

{$mode objfpc}{$H+}

uses
  LetsAssistCursorProtocol,
  SysUtils,
  Windows,
  WindowsCursorState;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

var
  CursorHandle: HCURSOR;
  HotspotX: Integer;
  HotspotY: Integer;
  Shape: TRemoteCursorShape;
begin
  for Shape := Low(TRemoteCursorShape) to High(TRemoteCursorShape) do
  begin
    CursorHandle := WindowsCursorHandle(Shape);
    Check(CursorHandle <> 0, 'Windows system cursor could not be loaded');
    Check(WindowsCursorHotspot(CursorHandle, HotspotX, HotspotY),
      'Windows system cursor hotspot could not be read');
    Check((HotspotX >= 0) and (HotspotY >= 0),
      'Windows system cursor hotspot is invalid');
  end;
  WriteLn('LetsAssist Windows remote cursor mapping tests: OK');
end.
