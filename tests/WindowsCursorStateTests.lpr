program WindowsCursorStateTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistCursorProtocol,
  SysUtils,
  Windows,
  WindowsCursorState;

type
  TMockCursorVisibilityApi = class(TInterfacedObject,
    IWindowsCursorVisibilityApi)
  public
    DisplayCount: Integer;
    SetCalls: Integer;
    function IsCursorVisible: Boolean;
    function SetCursorVisible(AVisible: Boolean): Integer;
  end;

function TMockCursorVisibilityApi.IsCursorVisible: Boolean;
begin
  Result := DisplayCount >= 0;
end;

function TMockCursorVisibilityApi.SetCursorVisible(
  AVisible: Boolean): Integer;
begin
  Inc(SetCalls);
  if AVisible then
    Inc(DisplayCount)
  else
    Dec(DisplayCount);
  Result := DisplayCount;
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

var
  Api: TMockCursorVisibilityApi;
  ApiInterface: IWindowsCursorVisibilityApi;
  CursorHandle: HCURSOR;
  HotspotX: Integer;
  HotspotY: Integer;
  Lease: TWindowsCursorVisibilityLease;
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
  Api := TMockCursorVisibilityApi.Create;
  Api.DisplayCount := -2;
  ApiInterface := Api;
  Lease := TWindowsCursorVisibilityLease.Create(ApiInterface);
  try
    Check(Lease.Acquire and Lease.Active and (Lease.Adjustments = 2) and
      (Api.DisplayCount = 0), 'Hidden cursor was not made visible');
    Check(Lease.Acquire and (Api.SetCalls = 2),
      'Repeated cursor visibility acquire was not idempotent');
    Lease.Release;
    Check(not Lease.Active and (Lease.Adjustments = 0) and
      (Api.DisplayCount = -2) and (Api.SetCalls = 4),
      'Cursor display count was not restored');
    Lease.Release;
    Check(Api.SetCalls = 4,
      'Repeated cursor visibility release was not idempotent');
  finally
    Lease.Free;
    ApiInterface := nil;
  end;
  WriteLn('LetsAssist Windows remote cursor mapping tests: OK');
end.
