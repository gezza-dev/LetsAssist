unit WindowsDxgiCaptureActivity;

{$mode objfpc}{$H+}
{$interfaces com}
{$pointermath on}

interface

uses D3D11DxgiMinimal, LetsAssistCaptureActivity, SysUtils, Windows;

const
  DXGI_ACTIVITY_MAX_METADATA_BYTES = 64 * 1024;

{ Called only while the current duplication frame is owned. Diagnostic failures
  are reported in the observation and never change capture or retry the driver. }
procedure ReadDxgiCaptureActivity(const ADuplication: IDXGIOutputDuplication;
  const AInfo: TDXGIOutDuplFrameInfo; AWidth, AHeight: Cardinal;
  var AScratch: TBytes; var AActivity: TCaptureActivity);

implementation

procedure ReadDxgiCaptureActivity(const ADuplication: IDXGIOutputDuplication;
  const AInfo: TDXGIOutDuplFrameInfo; AWidth, AHeight: Cardinal;
  var AScratch: TBytes; var AActivity: TCaptureActivity);
var
  Required, Index: Cardinal;
  Status: HRESULT;
  Rect: TRect;
  Moves: PDXGIOutDuplMoveRect;
  Dirty: PRect;
  Started, Finished, Frequency: Int64;
begin
  AActivity.Width := AWidth;
  AActivity.Height := AHeight;
  AActivity.MetadataBytes := AInfo.TotalMetadataBufferSize;
  AActivity.AccumulatedFrames := AInfo.AccumulatedFrames;
  AActivity.PresentQpc := AInfo.LastPresentTime;
  AActivity.Coalesced := AInfo.RectsCoalesced;
  AActivity.ProtectedMasked := AInfo.ProtectedContentMaskedOut;
  AActivity.PointerUpdated := AInfo.LastMouseUpdateTime <> 0;
  Started := 0; Frequency := 0;
  QueryPerformanceFrequency(Frequency);
  QueryPerformanceCounter(Started);
  try
    try
      if AInfo.TotalMetadataBufferSize > DXGI_ACTIVITY_MAX_METADATA_BYTES then
      begin
        AActivity.MetadataLimited := True;
        Exit;
      end;
      if AInfo.TotalMetadataBufferSize = 0 then
      begin
        AActivity.MetadataValid := True;
        Exit;
      end;
      if Length(AScratch) < AInfo.TotalMetadataBufferSize then
        SetLength(AScratch, AInfo.TotalMetadataBufferSize);
      Required := 0;
      Moves := PDXGIOutDuplMoveRect(@AScratch[0]);
      Status := ADuplication.GetFrameMoveRects(Length(AScratch), Moves, Required);
      if Status < 0 then
      begin AActivity.MetadataStatus := Status; Exit; end;
      if (Required > Cardinal(Length(AScratch))) or
        (Required mod SizeOf(TDXGIOutDuplMoveRect) <> 0) then
      begin AActivity.MetadataStatus := LongInt($8007000D); Exit; end;
      for Index := 1 to Required div SizeOf(TDXGIOutDuplMoveRect) do
      begin
        Rect := Moves[Index - 1].DestinationRect;
        AddCaptureActivityRect(AActivity, Rect.Left, Rect.Top, Rect.Right, Rect.Bottom, True);
      end;
      Required := 0;
      Dirty := PRect(@AScratch[0]);
      Status := ADuplication.GetFrameDirtyRects(Length(AScratch), Dirty, Required);
      if Status < 0 then
      begin AActivity.MetadataStatus := Status; Exit; end;
      if (Required > Cardinal(Length(AScratch))) or
        (Required mod SizeOf(TRect) <> 0) then
      begin AActivity.MetadataStatus := LongInt($8007000D); Exit; end;
      for Index := 1 to Required div SizeOf(TRect) do
      begin
        Rect := Dirty[Index - 1];
        AddCaptureActivityRect(AActivity, Rect.Left, Rect.Top, Rect.Right, Rect.Bottom, False);
      end;
      AActivity.MetadataValid := True;
    except
      on E: Exception do
      begin
        AActivity.MetadataValid := False;
        AActivity.MetadataStatus := LongInt($80004005);
      end;
    end;
  finally
    Finished := 0;
    QueryPerformanceCounter(Finished);
    if (Frequency > 0) and (Finished >= Started) then
      AActivity.MetadataMicroseconds := QWord(Finished - Started) * 1000000 div QWord(Frequency);
  end;
end;

end.
