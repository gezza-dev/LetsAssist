unit LetsAssistRemoteInputCoordinates;

{$mode objfpc}{$H+}

interface

procedure CalculatePreviewDisplayRect(AControlWidth, AControlHeight: Integer;
  AFrameWidth, AFrameHeight: Cardinal; out ADisplayLeft, ADisplayTop,
  ADisplayWidth, ADisplayHeight: Integer);
function NormalizePreviewPoint(AControlWidth, AControlHeight: Integer;
  AFrameWidth, AFrameHeight: Cardinal; AX, AY: Integer;
  out ANormalizedX, ANormalizedY: Word): Boolean;
function ShouldHideLocalPreviewCursor(AControlActive: Boolean;
  AControlWidth, AControlHeight: Integer; AFrameWidth, AFrameHeight: Cardinal;
  AX, AY: Integer): Boolean;

implementation

uses
  SysUtils;

procedure CalculatePreviewDisplayRect(AControlWidth, AControlHeight: Integer;
  AFrameWidth, AFrameHeight: Cardinal; out ADisplayLeft, ADisplayTop,
  ADisplayWidth, ADisplayHeight: Integer);
var
  Scale: Double;
begin
  ADisplayLeft := 0;
  ADisplayTop := 0;
  ADisplayWidth := 0;
  ADisplayHeight := 0;
  if (AControlWidth <= 0) or (AControlHeight <= 0) or
    (AFrameWidth = 0) or (AFrameHeight = 0) then
    Exit;
  Scale := AControlWidth / AFrameWidth;
  if AFrameHeight * Scale > AControlHeight then
    Scale := AControlHeight / AFrameHeight;
  ADisplayWidth := Round(AFrameWidth * Scale);
  ADisplayHeight := Round(AFrameHeight * Scale);
  ADisplayLeft := (AControlWidth - ADisplayWidth) div 2;
  ADisplayTop := (AControlHeight - ADisplayHeight) div 2;
end;

function NormalizePreviewPoint(AControlWidth, AControlHeight: Integer;
  AFrameWidth, AFrameHeight: Cardinal; AX, AY: Integer;
  out ANormalizedX, ANormalizedY: Word): Boolean;
var
  DisplayHeight: Integer;
  DisplayLeft: Integer;
  DisplayTop: Integer;
  DisplayWidth: Integer;
begin
  Result := False;
  ANormalizedX := 0;
  ANormalizedY := 0;
  if (AControlWidth < 2) or (AControlHeight < 2) or
    (AFrameWidth = 0) or (AFrameHeight = 0) then
    Exit;
  CalculatePreviewDisplayRect(AControlWidth, AControlHeight, AFrameWidth,
    AFrameHeight, DisplayLeft, DisplayTop, DisplayWidth, DisplayHeight);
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
