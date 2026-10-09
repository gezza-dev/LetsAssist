unit LetsAssistDisplayResolutionProtocol;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistDisplayModes;
const MAX_RESOLUTION_MESSAGE = 8192;
type
  TResolutionCommand = (rcList, rcSet, rcCatalog, rcError, rcLayout);
  TResolutionMessage = record
    Command: TResolutionCommand;
    Sequence, Catalog, Selected: Cardinal;
    Modes: TDisplayModes;
    Layout: TDesktopLayout;
  end;
function EncodeResolutionMessage(const M: TResolutionMessage): UTF8String;
function DecodeResolutionMessage(const Text: UTF8String;
  out M: TResolutionMessage): Boolean;
implementation
uses StrUtils;
function EncodeResolutionMessage(const M: TResolutionMessage): UTF8String;
var I: Integer;
begin
  case M.Command of
    rcList: Result:='list|'+IntToStr(M.Sequence);
    rcSet: Result:=Format('set|%d|%d|%d',[M.Sequence,M.Catalog,M.Selected]);
    rcError: Result:='error|'+IntToStr(M.Sequence);
    rcLayout: Result:=Format('layout|%d|%d|%d',
      [M.Sequence,M.Layout.Height,M.Layout.TopInset]);
    rcCatalog: begin
      Result:=Format('catalog|%d|%d|%d',[M.Sequence,M.Catalog,M.Selected]);
      for I:=0 to High(M.Modes) do
        Result:=Result+Format('|%d,%d,%d,%d',[M.Modes[I].Width,M.Modes[I].Height,
          M.Modes[I].PixelWidth,M.Modes[I].PixelHeight]);
    end;
  end;
end;
function DecodeResolutionMessage(const Text: UTF8String;
  out M: TResolutionMessage): Boolean;
var Parts, Values: TStringArray; I: Integer; N: QWord;
  function Number(const S: string; out V: Cardinal; Max: Cardinal=High(Cardinal)): Boolean;
  var J: Integer;
  begin
    V:=0;Result:=False;
    if (S='') or (Length(S)>10) then Exit;
    for J:=1 to Length(S) do if not (S[J] in ['0'..'9']) then Exit;
    if not TryStrToQWord(S,N) or (N>Max) then Exit;
    V:=N;Result:=True;
  end;
begin
  Result:=False;M:=Default(TResolutionMessage);
  if (Length(Text)=0) or (Length(Text)>MAX_RESOLUTION_MESSAGE) then Exit;
  Parts:=SplitString(Text,'|');
  if (Length(Parts)<2) or not Number(Parts[1],M.Sequence) or (M.Sequence=0) then Exit;
  if Parts[0]='list' then M.Command:=rcList
  else if Parts[0]='set' then M.Command:=rcSet
  else if Parts[0]='catalog' then M.Command:=rcCatalog
  else if Parts[0]='error' then M.Command:=rcError
  else if Parts[0]='layout' then M.Command:=rcLayout else Exit;
  if M.Command in [rcList,rcError] then Exit(Length(Parts)=2);
  if M.Command=rcLayout then
    Exit((Length(Parts)=4) and Number(Parts[2],M.Layout.Height,32768) and
      (M.Layout.Height>0) and Number(Parts[3],M.Layout.TopInset,32768) and
      (M.Layout.TopInset<=M.Layout.Height div 4));
  if (Length(Parts)<4) or not Number(Parts[2],M.Catalog) or (M.Catalog=0) or
    not Number(Parts[3],M.Selected,MAX_DISPLAY_MODES) then Exit;
  if M.Command=rcSet then Exit((Length(Parts)=4) and (M.Selected>0));
  if (Length(Parts)>MAX_DISPLAY_MODES+4) or (M.Selected>Cardinal(Length(Parts)-4)) then Exit;
  SetLength(M.Modes,Length(Parts)-4);
  for I:=0 to High(M.Modes) do begin
    Values:=SplitString(Parts[I+4],',');
    if (Length(Values)<>4) or not Number(Values[0],M.Modes[I].Width,32768) or
      not Number(Values[1],M.Modes[I].Height,32768) or
      not Number(Values[2],M.Modes[I].PixelWidth,32768) or
      not Number(Values[3],M.Modes[I].PixelHeight,32768) then Exit;
    if (M.Modes[I].Width=0) or (M.Modes[I].Height=0) or
      (M.Modes[I].PixelWidth=0) or (M.Modes[I].PixelHeight=0) then Exit;
  end;
  Result:=True;
end;
end.
