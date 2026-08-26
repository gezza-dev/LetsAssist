unit LetsAssistRemoteInputCoordinates;

{$mode objfpc}{$H+}

interface

function NormalizePreviewPoint(AControlWidth, AControlHeight: Integer;
  AFrameWidth, AFrameHeight: Cardinal; AX, AY: Integer;
  out ANormalizedX, ANormalizedY: Word): Boolean;
function ShouldHideLocalPreviewCursor(AControlActive: Boolean;
  AControlWidth, AControlHeight: Integer; AFrameWidth, AFrameHeight: Cardinal;
  AX, AY: Integer): Boolean;

implementation

uses
  SysUtils;

function NormalizePreviewPoint(AControlWidth, AControlHeight: Integer;
  AFrameWidth, AFrameHeight: Cardinal; AX, AY: Integer;
  out ANormalizedX, ANormalizedY: Word): Boolean;
var
  DisplayHeight: Integer;
  DisplayLeft: Integer;
  DisplayTop: Integer;
  DisplayWidth: Integer;
  Scale: Double;
begin
  Result := False;
  ANormalizedX := 0;
  ANormalizedY := 0;
  if (AControlWidth < 2) or (AControlHeight < 2) or
    (AFrameWidth = 0) or (AFrameHeight = 0) then
    Exit;
  Scale := AControlWidth / AFrameWidth;
  if AFrameHeight * Scale > AControlHeight then
    Scale := AControlHeight / AFrameHeight;
  DisplayWidth := Round(AFrameWidth * Scale);
  DisplayHeight := Round(AFrameHeight * Scale);
  DisplayLeft := (AControlWidth - DisplayWidth) div 2;
  DisplayTop := (AControlHeight - DisplayHeight) div 2;
  if (DisplayWidth < 2) or (DisplayHeight < 2) or
    (AX < DisplayLeft) or (AX >= DisplayLeft + DisplayWidth) or
    (AY < DisplayTop) or (AY >= DisplayTop + DisplayHeight) then
    Exit;
  ANormalizedX := Word((Int64(AX - DisplayLeft) * 65535) div
    (DisplayWidth - 1));
  ANormalizedY := Word((Int64(AY - DisplayTop) * 65535) div
    (DisplayHeight - 1));
  Result := True;
end;

function ShouldHideLocalPreviewCursor(AControlActive: Boolean;
  AControlWidth, AControlHeight: Integer; AFrameWidth, AFrameHeight: Cardinal;
  AX, AY: Integer): Boolean;
var
  NormalizedX: Word;
  NormalizedY: Word;
begin
  Result := AControlActive and NormalizePreviewPoint(AControlWidth,
    AControlHeight, AFrameWidth, AFrameHeight, AX, AY, NormalizedX,
    NormalizedY);
end;

end.
