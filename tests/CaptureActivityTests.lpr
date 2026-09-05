program CaptureActivityTests;

{$mode objfpc}{$H+}
{$interfaces com}
{$pointermath on}

uses D3D11DxgiMinimal, LetsAssistCaptureActivity, SysUtils, Types, Windows,
  WindowsDxgiCaptureActivity;

type
  TFakeDuplication = class(TInterfacedObject, IDXGIOutputDuplication)
  public
    Mode, Calls: Integer;
    procedure Reserved3; stdcall;
    procedure Reserved4; stdcall;
    procedure Reserved5; stdcall;
    function GetParent(constref AIID: TGUID; out AParent): HRESULT; stdcall;
    procedure Reserved7; stdcall;
    function AcquireNextFrame(ATimeoutMilliseconds: Cardinal;
      out AFrameInfo: TDXGIOutDuplFrameInfo; out ADesktopResource: IUnknown): HRESULT; stdcall;
    function GetFrameDirtyRects(ABufferSize: Cardinal; ABuffer: PRect;
      out ARequiredBytes: Cardinal): HRESULT; stdcall;
    function GetFrameMoveRects(ABufferSize: Cardinal; ABuffer: PDXGIOutDuplMoveRect;
      out ARequiredBytes: Cardinal): HRESULT; stdcall;
    procedure Reserved11; stdcall;
    procedure Reserved12; stdcall;
    procedure Reserved13; stdcall;
    function ReleaseFrame: HRESULT; stdcall;
  end;

var Passed: Integer;

procedure Check(AValue: Boolean; const AMessage: string);
begin
  if not AValue then raise Exception.Create(AMessage);
  Inc(Passed);
  WriteLn('PASS ', AMessage);
end;

procedure TFakeDuplication.Reserved3; stdcall; begin end;
procedure TFakeDuplication.Reserved4; stdcall; begin end;
procedure TFakeDuplication.Reserved5; stdcall; begin end;
procedure TFakeDuplication.Reserved7; stdcall; begin end;
procedure TFakeDuplication.Reserved11; stdcall; begin end;
procedure TFakeDuplication.Reserved12; stdcall; begin end;
procedure TFakeDuplication.Reserved13; stdcall; begin end;
function TFakeDuplication.GetParent(constref AIID: TGUID; out AParent): HRESULT; stdcall;
begin Pointer(AParent) := nil; Result := E_NOINTERFACE; end;
function TFakeDuplication.AcquireNextFrame(ATimeoutMilliseconds: Cardinal;
  out AFrameInfo: TDXGIOutDuplFrameInfo; out ADesktopResource: IUnknown): HRESULT; stdcall;
begin
  AFrameInfo := Default(TDXGIOutDuplFrameInfo); ADesktopResource := nil; Result := E_NOTIMPL;
end;
function TFakeDuplication.ReleaseFrame: HRESULT; stdcall;
begin Result := S_OK; end;

function TFakeDuplication.GetFrameMoveRects(ABufferSize: Cardinal;
  ABuffer: PDXGIOutDuplMoveRect; out ARequiredBytes: Cardinal): HRESULT; stdcall;
begin
  Inc(Calls);
  ARequiredBytes := SizeOf(TDXGIOutDuplMoveRect);
  if Mode = 1 then Exit(HRESULT($887A0003)); { MORE_DATA: do not retry. }
  if Mode = 2 then begin ARequiredBytes := ABufferSize + 24; Exit(S_OK); end;
  if Mode = 3 then begin ARequiredBytes := 1; Exit(S_OK); end;
  if Mode = 4 then raise Exception.Create('Synthetic driver exception');
  if ABufferSize < ARequiredBytes then Exit(E_INVALIDARG);
  ABuffer^.SourcePoint.X := 1; ABuffer^.SourcePoint.Y := 2;
  ABuffer^.DestinationRect := Types.Rect(10, 20, 30, 40);
  Result := S_OK;
end;

function TFakeDuplication.GetFrameDirtyRects(ABufferSize: Cardinal;
  ABuffer: PRect; out ARequiredBytes: Cardinal): HRESULT; stdcall;
begin
  Inc(Calls);
  ARequiredBytes := 2 * SizeOf(TRect);
  if Mode = 5 then Exit(HRESULT($887A0026)); { ACCESS_LOST }
  if Mode = 6 then begin ARequiredBytes := 1; Exit(S_OK); end;
  if ABufferSize < ARequiredBytes then Exit(E_INVALIDARG);
  ABuffer[0] := Types.Rect(-5, -5, 10, 10);
  ABuffer[1] := Types.Rect(90, 90, 200, 200);
  Result := S_OK;
end;

procedure Run;
var
  Fake: TFakeDuplication;
  Duplication: IDXGIOutputDuplication;
  Info: TDXGIOutDuplFrameInfo;
  Activity: TCaptureActivity;
  Stats, Previous: TCaptureActivityStatistics;
  Scratch: TBytes;
  SavedBuffer: Pointer;
  Mode, Before: Integer;
  Text: string;
begin
  Fake := TFakeDuplication.Create;
  Duplication := Fake;
  Info := Default(TDXGIOutDuplFrameInfo);
  Info.TotalMetadataBufferSize := 64;
  Info.LastPresentTime := 12345;
  Info.AccumulatedFrames := 3;
  Info.RectsCoalesced := True;
  Activity := Default(TCaptureActivity);
  Activity.Kind := cakDesktop;
  ReadDxgiCaptureActivity(Duplication, Info, 100, 100, Scratch, Activity);
  Check(Activity.MetadataValid and (Activity.DirtyRects = 2) and
    (Activity.MoveRects = 1), 'dirty and move metadata retrieved through COM slots');
  Check((Activity.DirtyArea = 200) and (Activity.MoveArea = 400) and
    (Activity.DirtyBounds.Left = 0) and (Activity.DirtyBounds.Right = 100),
    'rectangles clip to texture bounds and retain their bounding box');
  Check(not Activity.FullDirtyRect and Activity.Coalesced and
    (Activity.AccumulatedFrames = 3), 'two distant small rectangles are not classified as a full dirty rectangle');
  SavedBuffer := @Scratch[0];
  Activity := Default(TCaptureActivity);
  Activity.Kind := cakDesktop;
  ReadDxgiCaptureActivity(Duplication, Info, 100, 100, Scratch, Activity);
  Check(@Scratch[0] = SavedBuffer, 'metadata buffer is reused');
  Stats := Default(TCaptureActivityStatistics);
  AccumulateCaptureActivity(Stats, Activity);
  Check((Stats.MetadataFrames = 1) and (Stats.DirtyCoverageSum = 20) and
    (Stats.MoveCoverageSum = 40), 'coverage uses capped area sums in per mille');
  Previous := Stats;
  AccumulateCaptureActivity(Stats, Activity);
  Text := CaptureActivityStatisticsText(Stats, Previous, 'interval');
  Check((Pos('metadata ok/error/limited 1/0/0', Text) > 0) and
    (Pos('avg dirty/move 2.0/4.0%', Text) > 0), 'interval logging reports deltas rather than repeated cumulative totals');

  for Mode := 1 to 6 do
  begin
    Fake.Mode := Mode;
    Before := Fake.Calls;
    Activity := Default(TCaptureActivity);
    Activity.Kind := cakDesktop;
    ReadDxgiCaptureActivity(Duplication, Info, 100, 100, Scratch, Activity);
    Check(not Activity.MetadataValid and (Activity.MetadataStatus <> 0) and
      (Fake.Calls - Before <= 2), 'metadata failure is bounded and nonfatal, mode ' + IntToStr(Mode));
    AccumulateCaptureActivity(Stats, Activity);
  end;
  Check((Stats.MetadataFailures = 6) and (Stats.DirtyRects = 4) and
    (Stats.MoveRects = 2), 'partial or failed metadata does not contaminate rectangle totals');
  Before := Fake.Calls;
  Info.TotalMetadataBufferSize := DXGI_ACTIVITY_MAX_METADATA_BYTES + 1;
  Activity := Default(TCaptureActivity); Activity.Kind := cakDesktop;
  ReadDxgiCaptureActivity(Duplication, Info, 100, 100, Scratch, Activity);
  AccumulateCaptureActivity(Stats, Activity);
  Check(Activity.MetadataLimited and (Length(Scratch) = 64) and
    (Fake.Calls = Before), 'oversized metadata is counted without allocating or querying');
  Info.TotalMetadataBufferSize := 0;
  Activity := Default(TCaptureActivity); Activity.Kind := cakDesktop;
  ReadDxgiCaptureActivity(Duplication, Info, 100, 100, Scratch, Activity);
  AccumulateCaptureActivity(Stats, Activity);
  Check(Activity.MetadataValid and (Fake.Calls = Before) and (Stats.EmptyFrames = 1),
    'zero metadata is distinguished from a failed metadata query');
  Activity.Kind := cakPointerOnly; AccumulateCaptureActivity(Stats, Activity);
  Activity.Kind := cakTimeout; AccumulateCaptureActivity(Stats, Activity);
  Activity.Kind := cakUnavailable; AccumulateCaptureActivity(Stats, Activity);
  Check((Stats.PointerOnlyFrames = 1) and (Stats.Timeouts = 1) and
    (Stats.Unavailable = 1), 'empty capture reasons are counted separately');

  Activity := Default(TCaptureActivity);
  Activity.Width := 100; Activity.Height := 100;
  AddCaptureActivityRect(Activity, 0, 0, 90, 90, False);
  AddCaptureActivityRect(Activity, 0, 0, 90, 90, False);
  Check((Activity.DirtyArea = 10000) and not Activity.FullDirtyRect,
    'overlap caps area sum without pretending to be a pixel union');
  AddCaptureActivityRect(Activity, Low(LongInt), Low(LongInt), High(LongInt), High(LongInt), False);
  Check(Activity.FullDirtyRect and (Activity.DirtyArea = 10000),
    'large signed coordinates clip without overflow');
  AddCaptureActivityRect(Activity, 30, 30, 20, 20, False);
  AddCaptureActivityRect(Activity, 200, 200, 210, 210, True);
  Check(Activity.InvalidRects = 2, 'inverted and outside rectangles are reported');
  Duplication := nil;
end;

begin
  try
    Run;
    WriteLn(Format('Capture activity diagnostics: %d passed', [Passed]));
  except
    on E: Exception do begin WriteLn(StdErr, E.ClassName, ': ', E.Message); Halt(1); end;
  end;
end.
