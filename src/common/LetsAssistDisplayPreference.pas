unit LetsAssistDisplayPreference;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistCaptureIntf,
  SysUtils;

type
  { Region describes the remembered desktop, not a portable input coordinate
    space. NativeId is ephemeral and must be resolved again before capture. }
  TCaptureDisplayInfo = record
    Region: TCaptureRegion;
    Primary: Boolean;
    NativeId: QWord;
  end;
  TCaptureDisplayList = array of TCaptureDisplayInfo;

{ Which screen this machine shared last time, remembered between runs.

  The list is rebuilt at every start and has always selected the primary
  screen, so a person with two screens who shares the second one chose it
  again at every launch - and, until 0.3.168, chose it into a control that
  did nothing. The choice is worth keeping because it is a property of the
  machine and the way somebody uses it, not of a session.

  Remembered by geometry rather than by position in the list. The order the
  system reports screens in is not guaranteed and not stable, so an index
  would silently come back pointing at a different screen; the size and
  position are what the rest of the application already uses to say which
  screen it means, and they are what a person recognises in the log. When the
  remembered screen is not there - unplugged, or a dock left behind - nothing
  matches, and that is an answer rather than a failure: the caller falls back
  to the primary one and says so. }

const
  { One line, and its shape is deliberately the shape the log already uses for
    a screen, so that the file and the log read the same way. }
  DISPLAY_PREFERENCE_PREFIX = 'display ';

{ The remembered form of a screen. }
function FormatRememberedDisplay(const ARegion: TCaptureRegion): string;

{ Reads one back. False for anything that is not a line this wrote - an empty
  file, a truncated write, a file somebody edited. }
function ParseRememberedDisplay(const AText: string;
  out ARegion: TCaptureRegion): Boolean;

{ Which of the screens now present is the remembered one, or -1 when none of
  them is.

  Matched exactly. A screen whose resolution or position has changed is, for
  this purpose, a different screen: capture is aimed by rectangle, and aiming
  at a remembered rectangle that no longer describes anything is how a capture
  ends up showing part of one screen and part of another. }
function IndexOfRememberedDisplay(const ARegions: array of TCaptureRegion;
  const ARemembered: TCaptureRegion): Integer;

implementation

function FormatRememberedDisplay(const ARegion: TCaptureRegion): string;
begin
  Result := Format('%s%dx%d at %d,%d', [DISPLAY_PREFERENCE_PREFIX,
    ARegion.Width, ARegion.Height, ARegion.Left, ARegion.Top]);
end;

function ParseRememberedDisplay(const AText: string;
  out ARegion: TCaptureRegion): Boolean;
var
  At: SizeInt;
  Comma: SizeInt;
  Cross: SizeInt;
  Height: Integer;
  Left: Integer;
  Line: string;
  Top: Integer;
  Width: Integer;
begin
  Result := False;
  ARegion := Default(TCaptureRegion);
  Line := Trim(AText);
  if Copy(Line, 1, Length(DISPLAY_PREFERENCE_PREFIX)) <>
    DISPLAY_PREFERENCE_PREFIX then
    Exit;
  Line := Copy(Line, Length(DISPLAY_PREFERENCE_PREFIX) + 1, Length(Line));
  Cross := Pos('x', Line);
  At := Pos(' at ', Line);
  if (Cross = 0) or (At = 0) or (Cross > At) then
    Exit;
  Comma := Pos(',', Line);
  if (Comma = 0) or (Comma < At) then
    Exit;
  if not TryStrToInt(Copy(Line, 1, Cross - 1), Width) then
    Exit;
  if not TryStrToInt(Copy(Line, Cross + 1, At - Cross - 1), Height) then
    Exit;
  if not TryStrToInt(Copy(Line, At + 4, Comma - At - 4), Left) then
    Exit;
  if not TryStrToInt(Copy(Line, Comma + 1, Length(Line)), Top) then
    Exit;
  { A screen with no extent is not a screen, and would match nothing anyway.
    Refused here so that the caller never has to think about it. }
  if (Width <= 0) or (Height <= 0) then
    Exit;
  ARegion.Left := Left;
  ARegion.Top := Top;
  ARegion.Width := Cardinal(Width);
  ARegion.Height := Cardinal(Height);
  Result := True;
end;

function IndexOfRememberedDisplay(const ARegions: array of TCaptureRegion;
  const ARemembered: TCaptureRegion): Integer;
var
  Index: Integer;
begin
  Result := -1;
  for Index := Low(ARegions) to High(ARegions) do
    if (ARegions[Index].Left = ARemembered.Left) and
      (ARegions[Index].Top = ARemembered.Top) and
      (ARegions[Index].Width = ARemembered.Width) and
      (ARegions[Index].Height = ARemembered.Height) then
      Exit(Index);
end;

end.
