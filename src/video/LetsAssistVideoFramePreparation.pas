unit LetsAssistVideoFramePreparation;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses LetsAssistCaptureIntf, LetsAssistVideoEncoderIntf, SysUtils;

type
  { Called serially on the capture thread. Each successful result owns a new
    immutable surface; failures leave the source untouched for CPU fallback. }
  IVideoFrameScaler = interface
    ['{B44F9FA9-A931-419B-A49D-190D32287537}']
    function TryScale(const ASource: TCaptureFrame; AWidth, AHeight: Cardinal;
      out ASurface: ICaptureFrameSurface; out AFailure: string): Boolean;
  end;

  TVideoFramePreparationStatistics = record
    Frames, PassthroughFrames, GpuResizeFrames, CpuResizeFrames: QWord;
    ReadbackFrames, GpuFallbacks: QWord;
    TotalMilliseconds, MaximumMilliseconds, ReadbackMilliseconds: QWord;
    CpuResizeMilliseconds, GpuResizeCallMilliseconds: QWord;
    SourceWidth, SourceHeight, OutputWidth, OutputHeight: Cardinal;
    LastGpuFailure: string;
  end;

procedure PrepareEncoderFrame(const ASource: TCaptureFrame;
  AMaximumWidth, AMaximumHeight: Cardinal; out ADestination: TCaptureFrame;
  out AUsesDestination: Boolean; out AStatistics: TVideoFramePreparationStatistics;
  const AScaler: IVideoFrameScaler = nil; AAlignment: Cardinal = 2);
procedure AccumulateFramePreparationStatistics(
  var ATotal: TVideoFramePreparationStatistics;
  const ASample: TVideoFramePreparationStatistics);
function FramePreparationStatisticsText(
  const AStatistics: TVideoFramePreparationStatistics): string;

implementation

function FramePreparationStatisticsText(
  const AStatistics: TVideoFramePreparationStatistics): string;

  function Average(ATotal, ACount: QWord): QWord;
  begin
    if ACount = 0 then Result := 0 else Result := ATotal div ACount;
  end;

begin
  with AStatistics do
    Result := Format('Video preparation: %dx%d -> %dx%d, frames %d, ' +
      'passthrough/GPU resize/CPU resize/readback/fallback %d/%d/%d/%d/%d, ' +
      'average total/readback/CPU resize/GPU submission %d/%d/%d/%d ms, ' +
      'maximum preparation %d ms',
      [SourceWidth, SourceHeight, OutputWidth, OutputHeight, Frames,
       PassthroughFrames, GpuResizeFrames, CpuResizeFrames, ReadbackFrames,
       GpuFallbacks, Average(TotalMilliseconds, Frames),
       Average(ReadbackMilliseconds, ReadbackFrames),
       Average(CpuResizeMilliseconds, CpuResizeFrames),
       Average(GpuResizeCallMilliseconds, GpuResizeFrames + GpuFallbacks),
       MaximumMilliseconds]);
  if AStatistics.LastGpuFailure <> '' then
    Result := Result + '; GPU fallback reason: ' + AStatistics.LastGpuFailure;
end;

procedure AccumulateFramePreparationStatistics(
  var ATotal: TVideoFramePreparationStatistics;
  const ASample: TVideoFramePreparationStatistics);
begin
  Inc(ATotal.Frames, ASample.Frames);
  Inc(ATotal.PassthroughFrames, ASample.PassthroughFrames);
  Inc(ATotal.GpuResizeFrames, ASample.GpuResizeFrames);
  Inc(ATotal.CpuResizeFrames, ASample.CpuResizeFrames);
  Inc(ATotal.ReadbackFrames, ASample.ReadbackFrames);
  Inc(ATotal.GpuFallbacks, ASample.GpuFallbacks);
  Inc(ATotal.TotalMilliseconds, ASample.TotalMilliseconds);
  Inc(ATotal.ReadbackMilliseconds, ASample.ReadbackMilliseconds);
  Inc(ATotal.CpuResizeMilliseconds, ASample.CpuResizeMilliseconds);
  Inc(ATotal.GpuResizeCallMilliseconds, ASample.GpuResizeCallMilliseconds);
  if ASample.MaximumMilliseconds > ATotal.MaximumMilliseconds then
    ATotal.MaximumMilliseconds := ASample.MaximumMilliseconds;
  ATotal.SourceWidth := ASample.SourceWidth;
  ATotal.SourceHeight := ASample.SourceHeight;
  ATotal.OutputWidth := ASample.OutputWidth;
  ATotal.OutputHeight := ASample.OutputHeight;
  if ASample.LastGpuFailure <> '' then
    ATotal.LastGpuFailure := ASample.LastGpuFailure;
end;

procedure PrepareEncoderFrame(const ASource: TCaptureFrame;
  AMaximumWidth, AMaximumHeight: Cardinal; out ADestination: TCaptureFrame;
  out AUsesDestination: Boolean; out AStatistics: TVideoFramePreparationStatistics;
  const AScaler: IVideoFrameScaler; AAlignment: Cardinal);
var
  StartedAt, StageStartedAt: QWord;
  Channel: Integer;
  DestinationOffset: QWord;
  InverseXWeight: QWord;
  InverseYWeight: QWord;
  SourceBottomLeftOffset: QWord;
  SourceBottomRightOffset: QWord;
  SourceTopLeftOffset: QWord;
  SourceTopRightOffset: QWord;
  SourceFrame: TCaptureFrame;
  SourceWasMaterialized: Boolean;
  TargetHeight: Cardinal;
  TargetWidth: Cardinal;
  WeightBottomLeft: QWord;
  WeightBottomRight: QWord;
  WeightedValue: QWord;
  WeightTopLeft: QWord;
  WeightTopRight: QWord;
  X: Cardinal;
  XFixed: QWord;
  XLeft: Cardinal;
  XRight: Cardinal;
  XWeight: QWord;
  Y: Cardinal;
  YBottom: Cardinal;
  YFixed: QWord;
  YTop: Cardinal;
  YWeight: QWord;
begin
  ADestination := Default(TCaptureFrame);
  AUsesDestination := False;
  AStatistics := Default(TVideoFramePreparationStatistics);
  StartedAt := GetTickCount64;
  if not (AAlignment in [2, 16]) then
    raise EVideoEncoder.Create('Frame alignment must be 2 or 16');
  if (AMaximumWidth < 2) or (AMaximumHeight < 2) then
    raise EVideoEncoder.Create('Maximum frame dimensions are too small');
  if (ASource.Width = 0) or (ASource.Height = 0) or
    (ASource.Stride < ASource.Width * 4) or
    not CaptureFrameHasStorage(ASource) then
    raise EVideoEncoder.Create('Captured BGRA frame geometry is invalid');
  TargetWidth := ASource.Width;
  TargetHeight := ASource.Height;
  if TargetWidth > AMaximumWidth then
  begin
    TargetHeight := Cardinal((QWord(TargetHeight) * AMaximumWidth) div
      TargetWidth);
    TargetWidth := AMaximumWidth;
  end;
  if TargetHeight > AMaximumHeight then
  begin
    TargetWidth := Cardinal((QWord(TargetWidth) * AMaximumHeight) div
      TargetHeight);
    TargetHeight := AMaximumHeight;
  end;
  TargetWidth := TargetWidth and not Cardinal(AAlignment - 1);
  TargetHeight := TargetHeight and not Cardinal(AAlignment - 1);
  if (TargetWidth < 2) or (TargetHeight < 2) then
    raise EVideoEncoder.Create('Captured frame is too small for H.264');
  AStatistics.Frames := 1;
  AStatistics.SourceWidth := ASource.Width;
  AStatistics.SourceHeight := ASource.Height;
  AStatistics.OutputWidth := TargetWidth;
  AStatistics.OutputHeight := TargetHeight;
  try
  AUsesDestination := (TargetWidth <> ASource.Width) or
    (TargetHeight <> ASource.Height);
  if not AUsesDestination then
  begin
    AStatistics.PassthroughFrames := 1;
    Exit;
  end;
  ADestination.Width := TargetWidth;
  ADestination.Height := TargetHeight;
  ADestination.Stride := TargetWidth * 4;
  ADestination.PixelFormat := ASource.PixelFormat;
  ADestination.TimestampMilliseconds := ASource.TimestampMilliseconds;
  if Assigned(AScaler) and Assigned(ASource.Surface) then
  begin
    StageStartedAt := GetTickCount64;
    if AScaler.TryScale(ASource, TargetWidth, TargetHeight,
      ADestination.Surface, AStatistics.LastGpuFailure) then
    begin
      if not Assigned(ADestination.Surface) then
        raise EVideoEncoder.Create('GPU scaler returned no surface');
      AStatistics.GpuResizeCallMilliseconds := GetTickCount64 - StageStartedAt;
      AStatistics.GpuResizeFrames := 1;
      Exit;
    end;
    ADestination.Surface := nil;
    AStatistics.GpuResizeCallMilliseconds := GetTickCount64 - StageStartedAt;
    if AStatistics.LastGpuFailure <> '' then
      AStatistics.GpuFallbacks := 1;
  end;
  SourceFrame := ASource;
  SourceWasMaterialized := Length(SourceFrame.Pixels) = 0;
  try
  if SourceWasMaterialized then
  begin
    StageStartedAt := GetTickCount64;
    MaterializeCaptureFrame(SourceFrame);
    AStatistics.ReadbackMilliseconds := GetTickCount64 - StageStartedAt;
    AStatistics.ReadbackFrames := 1;
  end;
  if Length(SourceFrame.Pixels) <
    QWord(SourceFrame.Stride) * SourceFrame.Height then
    raise EVideoEncoder.Create('Captured BGRA frame pixels are truncated');
  StageStartedAt := GetTickCount64;
  SetLength(ADestination.Pixels,
    QWord(ADestination.Stride) * ADestination.Height);
    for Y := 0 to TargetHeight - 1 do
    begin
    YFixed := ((QWord(Y) * (SourceFrame.Height - 1)) shl 16) div
      (TargetHeight - 1);
    YTop := Cardinal(YFixed shr 16);
    YBottom := YTop + 1;
    if YBottom >= SourceFrame.Height then
      YBottom := SourceFrame.Height - 1;
    YWeight := YFixed and $FFFF;
    InverseYWeight := $10000 - YWeight;
    for X := 0 to TargetWidth - 1 do
    begin
      XFixed := ((QWord(X) * (SourceFrame.Width - 1)) shl 16) div
        (TargetWidth - 1);
      XLeft := Cardinal(XFixed shr 16);
      XRight := XLeft + 1;
      if XRight >= SourceFrame.Width then
        XRight := SourceFrame.Width - 1;
      XWeight := XFixed and $FFFF;
      InverseXWeight := $10000 - XWeight;
      WeightTopLeft := InverseXWeight * InverseYWeight;
      WeightTopRight := XWeight * InverseYWeight;
      WeightBottomLeft := InverseXWeight * YWeight;
      WeightBottomRight := XWeight * YWeight;
      SourceTopLeftOffset := QWord(YTop) * SourceFrame.Stride +
        QWord(XLeft) * 4;
      SourceTopRightOffset := QWord(YTop) * SourceFrame.Stride +
        QWord(XRight) * 4;
      SourceBottomLeftOffset := QWord(YBottom) * SourceFrame.Stride +
        QWord(XLeft) * 4;
      SourceBottomRightOffset := QWord(YBottom) * SourceFrame.Stride +
        QWord(XRight) * 4;
      DestinationOffset := QWord(Y) * ADestination.Stride + QWord(X) * 4;
      for Channel := 0 to 3 do
      begin
        WeightedValue :=
          QWord(SourceFrame.Pixels[SourceTopLeftOffset + Channel]) *
          WeightTopLeft +
          QWord(SourceFrame.Pixels[SourceTopRightOffset + Channel]) *
          WeightTopRight +
          QWord(SourceFrame.Pixels[SourceBottomLeftOffset + Channel]) *
          WeightBottomLeft +
          QWord(SourceFrame.Pixels[SourceBottomRightOffset + Channel]) *
          WeightBottomRight;
        ADestination.Pixels[DestinationOffset + Channel] :=
          Byte((WeightedValue + (QWord(1) shl 31)) shr 32);
      end;
      end;
    end;
    AStatistics.CpuResizeMilliseconds := GetTickCount64 - StageStartedAt;
    AStatistics.CpuResizeFrames := 1;
  finally
    if SourceWasMaterialized then
      ClearCaptureFrame(SourceFrame);
  end;
  finally
    AStatistics.TotalMilliseconds := GetTickCount64 - StartedAt;
    AStatistics.MaximumMilliseconds := AStatistics.TotalMilliseconds;
  end;
end;


end.
