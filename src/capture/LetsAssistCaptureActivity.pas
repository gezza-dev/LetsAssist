unit LetsAssistCaptureActivity;

{$mode objfpc}{$H+}

interface

uses SysUtils;

type
  TCaptureActivityKind = (cakUnavailable, cakTimeout, cakPointerOnly, cakDesktop);
  TCaptureActivityBounds = record
    Left, Top, Right, Bottom: LongInt;
    Valid: Boolean;
  end;
  { Diagnostic observations only. None of these fields controls frame delivery. }
  TCaptureActivity = record
    Kind: TCaptureActivityKind;
    Width, Height, MetadataBytes, AccumulatedFrames: Cardinal;
    PresentQpc: Int64;
    Coalesced, ProtectedMasked, PointerUpdated, RepeatedPresent: Boolean;
    MetadataValid, MetadataLimited: Boolean;
    MetadataStatus: LongInt;
    MetadataMicroseconds: QWord;
    DirtyRects, MoveRects, InvalidRects: Cardinal;
    DirtyArea, MoveArea: QWord;
    FullDirtyRect: Boolean;
    DirtyBounds, MoveBounds: TCaptureActivityBounds;
  end;
  TCaptureActivityStatistics = record
    DesktopFrames, PointerOnlyFrames, Timeouts, Unavailable: QWord;
    MetadataFrames, MetadataFailures, MetadataLimited, EmptyFrames: QWord;
    DirtyRects, MoveRects, InvalidRects, FullDirtyFrames: QWord;
    CoalescedFrames, ProtectedFrames, PointerUpdates, RepeatedPresents: QWord;
    AccumulatedFrames, DirtyCoverageSum, MoveCoverageSum: QWord;
    MetadataMicroseconds, MaximumMetadataMicroseconds: QWord;
    LastDesktop: TCaptureActivity;
    LastMetadataStatus: LongInt;
  end;

procedure AddCaptureActivityRect(var AActivity: TCaptureActivity;
  ALeft, ATop, ARight, ABottom: LongInt; AMove: Boolean);
procedure AccumulateCaptureActivity(var AStatistics: TCaptureActivityStatistics;
  const AActivity: TCaptureActivity);
function CaptureActivityStatisticsText(const ACurrent,
  APrevious: TCaptureActivityStatistics; const ALabel: string): string;

implementation

procedure AddCaptureActivityRect(var AActivity: TCaptureActivity;
  ALeft, ATop, ARight, ABottom: LongInt; AMove: Boolean);
var
  L, T, R, B: Int64;
  Area, DesktopArea: QWord;
  Bounds: ^TCaptureActivityBounds;
  Sum: ^QWord;
begin
  L := ALeft; T := ATop; R := ARight; B := ABottom;
  if L < 0 then L := 0;
  if T < 0 then T := 0;
  if R > AActivity.Width then R := AActivity.Width;
  if B > AActivity.Height then B := AActivity.Height;
  if (L >= R) or (T >= B) then
  begin
    Inc(AActivity.InvalidRects);
    Exit;
  end;
  Area := QWord(R - L) * QWord(B - T);
  DesktopArea := QWord(AActivity.Width) * AActivity.Height;
  if AMove then
  begin
    Inc(AActivity.MoveRects);
    Bounds := @AActivity.MoveBounds;
    Sum := @AActivity.MoveArea;
  end
  else
  begin
    Inc(AActivity.DirtyRects);
    Bounds := @AActivity.DirtyBounds;
    Sum := @AActivity.DirtyArea;
    if Area = DesktopArea then AActivity.FullDirtyRect := True;
  end;
  { Overlapping rectangles are not a pixel union. Cap their area sum to one
    desktop and name that approximation explicitly in telemetry. }
  if Area >= DesktopArea - Sum^ then Sum^ := DesktopArea
  else Inc(Sum^, Area);
  if not Bounds^.Valid then
  begin
    Bounds^.Left := L; Bounds^.Top := T;
    Bounds^.Right := R; Bounds^.Bottom := B;
    Bounds^.Valid := True;
  end
  else
  begin
    if L < Bounds^.Left then Bounds^.Left := L;
    if T < Bounds^.Top then Bounds^.Top := T;
    if R > Bounds^.Right then Bounds^.Right := R;
    if B > Bounds^.Bottom then Bounds^.Bottom := B;
  end;
end;

procedure AccumulateCaptureActivity(var AStatistics: TCaptureActivityStatistics;
  const AActivity: TCaptureActivity);
var
  Area: QWord;
begin
  case AActivity.Kind of
    cakUnavailable: begin Inc(AStatistics.Unavailable); Exit; end;
    cakTimeout: begin Inc(AStatistics.Timeouts); Exit; end;
    cakPointerOnly: begin Inc(AStatistics.PointerOnlyFrames); Exit; end;
  end;
  Inc(AStatistics.DesktopFrames);
  AStatistics.LastDesktop := AActivity;
  Inc(AStatistics.AccumulatedFrames, AActivity.AccumulatedFrames);
  if AActivity.Coalesced then Inc(AStatistics.CoalescedFrames);
  if AActivity.ProtectedMasked then Inc(AStatistics.ProtectedFrames);
  if AActivity.PointerUpdated then Inc(AStatistics.PointerUpdates);
  if AActivity.RepeatedPresent then Inc(AStatistics.RepeatedPresents);
  Inc(AStatistics.MetadataMicroseconds, AActivity.MetadataMicroseconds);
  if AActivity.MetadataMicroseconds > AStatistics.MaximumMetadataMicroseconds then
    AStatistics.MaximumMetadataMicroseconds := AActivity.MetadataMicroseconds;
  if AActivity.MetadataLimited then
  begin Inc(AStatistics.MetadataLimited); Exit; end;
  if not AActivity.MetadataValid then
  begin
    Inc(AStatistics.MetadataFailures);
    AStatistics.LastMetadataStatus := AActivity.MetadataStatus;
    Exit;
  end;
  Inc(AStatistics.MetadataFrames);
  Inc(AStatistics.DirtyRects, AActivity.DirtyRects);
  Inc(AStatistics.MoveRects, AActivity.MoveRects);
  Inc(AStatistics.InvalidRects, AActivity.InvalidRects);
  if AActivity.FullDirtyRect then Inc(AStatistics.FullDirtyFrames);
  if (AActivity.DirtyRects = 0) and (AActivity.MoveRects = 0) and
    (AActivity.InvalidRects = 0) then Inc(AStatistics.EmptyFrames);
  Area := QWord(AActivity.Width) * AActivity.Height;
  if Area > 0 then
  begin
    Inc(AStatistics.DirtyCoverageSum, AActivity.DirtyArea * 1000 div Area);
    Inc(AStatistics.MoveCoverageSum, AActivity.MoveArea * 1000 div Area);
  end;
end;

function Delta(ACurrent, APrevious: QWord): QWord;
begin
  if ACurrent >= APrevious then Result := ACurrent - APrevious
  else Result := ACurrent;
end;

function BoundsText(const ABounds: TCaptureActivityBounds): string;
begin
  if not ABounds.Valid then Exit('none');
  Result := Format('%d,%d-%d,%d', [ABounds.Left, ABounds.Top,
    ABounds.Right, ABounds.Bottom]);
end;

function CaptureActivityStatisticsText(const ACurrent,
  APrevious: TCaptureActivityStatistics; const ALabel: string): string;
var
  Count, Desktop, Dirty, Moved, MeanTime: QWord;
  LastRegions: string;
begin
  Count := Delta(ACurrent.MetadataFrames, APrevious.MetadataFrames);
  Desktop := Delta(ACurrent.DesktopFrames, APrevious.DesktopFrames);
  Dirty := 0; Moved := 0; MeanTime := 0;
  if Count > 0 then
  begin
    Dirty := Delta(ACurrent.DirtyCoverageSum, APrevious.DirtyCoverageSum) div Count;
    Moved := Delta(ACurrent.MoveCoverageSum, APrevious.MoveCoverageSum) div Count;
  end;
  if Desktop > 0 then
    MeanTime := Delta(ACurrent.MetadataMicroseconds, APrevious.MetadataMicroseconds) div Desktop;
  LastRegions := 'unavailable';
  if (Desktop > 0) and ACurrent.LastDesktop.MetadataValid then
    LastRegions := Format('dirty[%s] move-dest[%s]',
      [BoundsText(ACurrent.LastDesktop.DirtyBounds), BoundsText(ACurrent.LastDesktop.MoveBounds)]);
  Result := Format('DXGI activity %s: desktop/pointer-only/timeout/unavailable %d/%d/%d/%d, '
    + 'metadata ok/error/limited %d/%d/%d, rects dirty/move/invalid %d/%d/%d, '
    + 'empty/full-rect/coalesced/protected %d/%d/%d/%d, accumulated %d, '
    + 'pointer-with-desktop/repeated-present %d/%d, area-sum-capped avg dirty/move %d.%d/%d.%d%%, '
    + 'metadata call avg/session-max %d/%d us, last %dx%d metadata %d bytes %s, last error 0x%s',
    [ALabel, Desktop, Delta(ACurrent.PointerOnlyFrames, APrevious.PointerOnlyFrames),
    Delta(ACurrent.Timeouts, APrevious.Timeouts), Delta(ACurrent.Unavailable, APrevious.Unavailable),
    Count, Delta(ACurrent.MetadataFailures, APrevious.MetadataFailures),
    Delta(ACurrent.MetadataLimited, APrevious.MetadataLimited),
    Delta(ACurrent.DirtyRects, APrevious.DirtyRects), Delta(ACurrent.MoveRects, APrevious.MoveRects),
    Delta(ACurrent.InvalidRects, APrevious.InvalidRects), Delta(ACurrent.EmptyFrames, APrevious.EmptyFrames),
    Delta(ACurrent.FullDirtyFrames, APrevious.FullDirtyFrames), Delta(ACurrent.CoalescedFrames, APrevious.CoalescedFrames),
    Delta(ACurrent.ProtectedFrames, APrevious.ProtectedFrames), Delta(ACurrent.AccumulatedFrames, APrevious.AccumulatedFrames),
    Delta(ACurrent.PointerUpdates, APrevious.PointerUpdates), Delta(ACurrent.RepeatedPresents, APrevious.RepeatedPresents),
    Dirty div 10, Dirty mod 10, Moved div 10, Moved mod 10, MeanTime, ACurrent.MaximumMetadataMicroseconds,
    ACurrent.LastDesktop.Width, ACurrent.LastDesktop.Height, ACurrent.LastDesktop.MetadataBytes, LastRegions,
    IntToHex(Cardinal(ACurrent.LastMetadataStatus), 8)]);
end;

end.
