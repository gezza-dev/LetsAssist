unit WindowsH264Bitstream;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TH264BitstreamFormat = (hbfUnknown, hbfAnnexB, hbfAvcc);

  TH264BitstreamInfo = record
    Format: TH264BitstreamFormat;
    NalUnits: Cardinal;
    HasSequenceParameterSet: Boolean;
    HasPictureParameterSet: Boolean;
    HasIdr: Boolean;
    AvccLengthSize: Byte;
  end;

function AnalyzeH264Bitstream(const AData: TBytes;
  out AInfo: TH264BitstreamInfo): Boolean;
function NormalizeH264ToAnnexB(const AData, AParameterSets: TBytes;
  out ANormalized, AExtractedParameterSets: TBytes;
  out AInfo: TH264BitstreamInfo): Boolean;

implementation

type
  TNalUnit = record
    Offset: Cardinal;
    Length: Cardinal;
  end;

  TNalUnitArray = array of TNalUnit;

function FindStartCode(const AData: TBytes; AFrom: Cardinal;
  out ALength: Cardinal): Cardinal;
var
  Index: Cardinal;
begin
  Result := High(Cardinal);
  ALength := 0;
  if Length(AData) < 3 then
    Exit;
  Index := AFrom;
  while Index + 2 < Cardinal(Length(AData)) do
  begin
    if (AData[Index] = 0) and (AData[Index + 1] = 0) then
    begin
      if AData[Index + 2] = 1 then
      begin
        Result := Index;
        ALength := 3;
        Exit;
      end;
      if (Index + 3 < Cardinal(Length(AData))) and
        (AData[Index + 2] = 0) and (AData[Index + 3] = 1) then
      begin
        Result := Index;
        ALength := 4;
        Exit;
      end;
    end;
    Inc(Index);
  end;
end;

procedure AddNalUnit(var AUnits: TNalUnitArray; AOffset, ALength: Cardinal);
var
  Count: Integer;
begin
  if ALength = 0 then
    Exit;
  Count := Length(AUnits);
  SetLength(AUnits, Count + 1);
  AUnits[Count].Offset := AOffset;
  AUnits[Count].Length := ALength;
end;

function ParseAnnexB(const AData: TBytes; out AUnits: TNalUnitArray): Boolean;
var
  Current: Cardinal;
  Next: Cardinal;
  StartLength: Cardinal;
begin
  SetLength(AUnits, 0);
  Current := FindStartCode(AData, 0, StartLength);
  if Current = High(Cardinal) then
    Exit(False);
  repeat
    Current := Current + StartLength;
    Next := FindStartCode(AData, Current, StartLength);
    if Next = High(Cardinal) then
    begin
      AddNalUnit(AUnits, Current, Cardinal(Length(AData)) - Current);
      Break;
    end;
    if Next > Current then
      AddNalUnit(AUnits, Current, Next - Current);
    Current := Next;
  until Current >= Cardinal(Length(AData));
  Result := Length(AUnits) > 0;
end;

function ReadBigEndian(const AData: TBytes; AOffset, ASize: Cardinal;
  out AValue: Cardinal): Boolean;
var
  Index: Cardinal;
begin
  AValue := 0;
  if (ASize = 0) or (ASize > 4) or
    (AOffset + ASize > Cardinal(Length(AData))) then
    Exit(False);
  for Index := 0 to ASize - 1 do
    AValue := (AValue shl 8) or AData[AOffset + Index];
  Result := True;
end;

function ParseAvcc(const AData: TBytes; ALengthSize: Cardinal;
  out AUnits: TNalUnitArray): Boolean;
var
  NalLength: Cardinal;
  Offset: Cardinal;
begin
  SetLength(AUnits, 0);
  Offset := 0;
  while Offset < Cardinal(Length(AData)) do
  begin
    if not ReadBigEndian(AData, Offset, ALengthSize, NalLength) then
      Exit(False);
    Inc(Offset, ALengthSize);
    if (NalLength = 0) or (NalLength > Cardinal(Length(AData)) - Offset) then
      Exit(False);
    AddNalUnit(AUnits, Offset, NalLength);
    Inc(Offset, NalLength);
  end;
  Result := (Length(AUnits) > 0) and
    (Offset = Cardinal(Length(AData)));
end;

procedure FillInfo(const AData: TBytes; const AUnits: TNalUnitArray;
  AFormat: TH264BitstreamFormat; ALengthSize: Byte;
  out AInfo: TH264BitstreamInfo);
var
  Index: Integer;
  NalType: Byte;
begin
  AInfo := Default(TH264BitstreamInfo);
  AInfo.Format := AFormat;
  AInfo.AvccLengthSize := ALengthSize;
  AInfo.NalUnits := Length(AUnits);
  for Index := 0 to Length(AUnits) - 1 do
  begin
    NalType := AData[AUnits[Index].Offset] and $1F;
    case NalType of
      5: AInfo.HasIdr := True;
      7: AInfo.HasSequenceParameterSet := True;
      8: AInfo.HasPictureParameterSet := True;
    end;
  end;
end;

function ParseBitstream(const AData: TBytes; out AUnits: TNalUnitArray;
  out AInfo: TH264BitstreamInfo): Boolean;
var
  LengthSize: Cardinal;
begin
  AInfo := Default(TH264BitstreamInfo);
  if ParseAnnexB(AData, AUnits) then
  begin
    FillInfo(AData, AUnits, hbfAnnexB, 0, AInfo);
    Exit(True);
  end;
  for LengthSize := 4 downto 1 do
    if ParseAvcc(AData, LengthSize, AUnits) then
    begin
      FillInfo(AData, AUnits, hbfAvcc, LengthSize, AInfo);
      Exit(True);
    end;
  SetLength(AUnits, 0);
  Result := False;
end;

procedure AppendBytes(var ADestination: TBytes; const ASource: TBytes);
var
  Offset: Integer;
  SourceLength: Integer;
begin
  SourceLength := Length(ASource);
  if SourceLength = 0 then
    Exit;
  Offset := Length(ADestination);
  SetLength(ADestination, Offset + SourceLength);
  Move(ASource[0], ADestination[Offset], SourceLength);
end;

procedure AppendStartCodeAndNal(var ADestination: TBytes;
  const AData: TBytes; const ANal: TNalUnit);
const
  START_CODE: array[0..3] of Byte = (0, 0, 0, 1);
var
  Offset: Integer;
begin
  Offset := Length(ADestination);
  SetLength(ADestination, Offset + 4 + ANal.Length);
  Move(START_CODE[0], ADestination[Offset], 4);
  Move(AData[ANal.Offset], ADestination[Offset + 4], ANal.Length);
end;

function ExtractParameterSets(const AData: TBytes;
  const AUnits: TNalUnitArray): TBytes;
var
  Index: Integer;
  NalType: Byte;
begin
  Result := nil;
  SetLength(Result, 0);
  for Index := 0 to Length(AUnits) - 1 do
  begin
    NalType := AData[AUnits[Index].Offset] and $1F;
    if (NalType = 7) or (NalType = 8) then
      AppendStartCodeAndNal(Result, AData, AUnits[Index]);
  end;
end;

function AnalyzeH264Bitstream(const AData: TBytes;
  out AInfo: TH264BitstreamInfo): Boolean;
var
  Units: TNalUnitArray;
begin
  Result := ParseBitstream(AData, Units, AInfo);
end;

function NormalizeH264ToAnnexB(const AData, AParameterSets: TBytes;
  out ANormalized, AExtractedParameterSets: TBytes;
  out AInfo: TH264BitstreamInfo): Boolean;
var
  Index: Integer;
  Units: TNalUnitArray;
begin
  SetLength(ANormalized, 0);
  SetLength(AExtractedParameterSets, 0);
  Result := ParseBitstream(AData, Units, AInfo);
  if not Result then
    Exit;
  AExtractedParameterSets := ExtractParameterSets(AData, Units);
  if (not AInfo.HasSequenceParameterSet or not AInfo.HasPictureParameterSet) and
    (Length(AParameterSets) > 0) then
    AppendBytes(ANormalized, AParameterSets);
  for Index := 0 to Length(Units) - 1 do
    AppendStartCodeAndNal(ANormalized, AData, Units[Index]);
  Result := Length(ANormalized) > 0;
end;

end.
