unit LetsAssistDisplayModes;
{$mode objfpc}{$H+}{$interfaces com}
interface
uses SysUtils, LetsAssistCaptureIntf;
const MAX_DISPLAY_MODES = 128;
type
  TDesktopLayout = record
    Height, TopInset: Cardinal; { Both in assisted desktop logical units. }
  end;
  IDisplayLayoutControl = interface
    ['{DF08C6D3-2A47-4CC1-8A7F-713E69884057}']
    function DesktopLayout: TDesktopLayout;
  end;
  TDisplayMode = record
    NativeId: Cardinal;
    Width, Height, PixelWidth, PixelHeight: Cardinal;
    RefreshRate: Double;
  end;
  TDisplayModes = array of TDisplayMode;
  TDisplayModeIndices = array of Integer;
  IDisplayModeControl = interface
    ['{1BF63E97-0A8B-4367-8DCC-5D8A14A65F51}']
    function Modes(out Current: Cardinal): TDisplayModes;
    procedure Apply(NativeId: Cardinal);
    procedure Restore;
    function CaptureRegion: TCaptureRegion;
  end;
procedure AddDisplayMode(var Modes: TDisplayModes; const Mode: TDisplayMode;
  Current: Cardinal);
{ The presentation order is independent of native catalog indices, which are
  retained for validated requests. The initial mode stays pinned separately. }
function SameDisplayModeSize(const A, B: TDisplayMode): Boolean;
function IsRetinaDisplayMode(const Mode: TDisplayMode): Boolean;
function OrderedDisplayModeIndices(const Modes: TDisplayModes;
  const Initial: TDisplayMode; HaveInitial: Boolean; out DefaultIndex: Integer): TDisplayModeIndices;
implementation
function SameDisplayModeSize(const A, B: TDisplayMode): Boolean;
begin
  Result := (A.Width=B.Width) and (A.Height=B.Height) and
    (A.PixelWidth=B.PixelWidth) and (A.PixelHeight=B.PixelHeight);
end;
function IsRetinaDisplayMode(const Mode: TDisplayMode): Boolean;
begin Result := (Mode.PixelWidth>Mode.Width) and (Mode.PixelHeight>Mode.Height); end;
function OrderedDisplayModeIndices(const Modes: TDisplayModes;
  const Initial: TDisplayMode; HaveInitial: Boolean; out DefaultIndex: Integer): TDisplayModeIndices;
var I,J,K: Integer; RetinaOnly,Duplicate:Boolean;
  function Greater(const A,B:TDisplayMode):Boolean;
  var AreaA,AreaB:QWord;
  begin
    AreaA:=QWord(A.Width)*A.Height;AreaB:=QWord(B.Width)*B.Height;
    if AreaA<>AreaB then Exit(AreaA>AreaB);
    if A.Width<>B.Width then Exit(A.Width>B.Width);
    if A.Height<>B.Height then Exit(A.Height>B.Height);
    if A.PixelWidth<>B.PixelWidth then Exit(A.PixelWidth>B.PixelWidth);
    Result:=A.PixelHeight>B.PixelHeight;
  end;
begin
  Result:=nil;DefaultIndex:=-1;
  RetinaOnly:=HaveInitial and IsRetinaDisplayMode(Initial);
  { Default retains its exact native geometry. Presentation groups by the
    logical dimensions printed in the menu, never by hidden backing sizes. }
  for I:=0 to High(Modes) do
    if HaveInitial and SameDisplayModeSize(Modes[I],Initial) then DefaultIndex:=I;
  for I:=0 to High(Modes) do begin
    if HaveInitial and (Modes[I].Width=Initial.Width) and
      (Modes[I].Height=Initial.Height) then Continue;
    if RetinaOnly and not IsRetinaDisplayMode(Modes[I]) then Continue;
    Duplicate:=False;
    for K:=0 to High(Result) do
      if (Modes[Result[K]].Width=Modes[I].Width) and
        (Modes[Result[K]].Height=Modes[I].Height) then begin
        { Prefer the higher-density variant, deterministically independent of
          the current mode and the driver's enumeration order. }
        if Greater(Modes[I],Modes[Result[K]]) then Result[K]:=I;
        Duplicate:=True;Break;
      end;
    if Duplicate then Continue;
    SetLength(Result,Length(Result)+1);J:=High(Result);
    while (J>0) and Greater(Modes[I],Modes[Result[J-1]]) do begin
      Result[J]:=Result[J-1];Dec(J);
    end;
    Result[J]:=I;
  end;
end;
procedure AddDisplayMode(var Modes: TDisplayModes; const Mode: TDisplayMode;
  Current: Cardinal);
var I: Integer;
begin
  if (Mode.Width=0) or (Mode.Height=0) or (Mode.PixelWidth=0) or
    (Mode.PixelHeight=0) or (Mode.Width>32768) or (Mode.Height>32768) or
    (Mode.PixelWidth>32768) or (Mode.PixelHeight>32768) then Exit;
  for I:=0 to High(Modes) do
    if (Modes[I].Width=Mode.Width) and (Modes[I].Height=Mode.Height) and
      (Modes[I].PixelWidth=Mode.PixelWidth) and (Modes[I].PixelHeight=Mode.PixelHeight) then begin
      if (Mode.NativeId=Current) or ((Modes[I].NativeId<>Current) and
        (Mode.RefreshRate>Modes[I].RefreshRate)) then Modes[I]:=Mode;
      Exit;
    end;
  if Length(Modes)>=MAX_DISPLAY_MODES then Exit;
  SetLength(Modes,Length(Modes)+1);Modes[High(Modes)]:=Mode;
end;
end.
