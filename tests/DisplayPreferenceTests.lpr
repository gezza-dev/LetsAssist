program DisplayPreferenceTests;

{$mode objfpc}{$H+}

{ Remembering which screen was shared.

  Small, and every way it can go wrong is silent. A preference that comes back
  pointing at a different screen shares the wrong desktop with somebody who
  asked for help, and does it without any error to notice: the capture
  succeeds, the picture is simply of the wrong thing. So the remembered form
  is written and read here in both directions, and the case that matters most
  is the one where the remembered screen is not there any more. }

uses
  LetsAssistCaptureIntf,
  LetsAssistDisplayPreference,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function Region(ALeft, ATop: Integer; AWidth, AHeight: Cardinal):
  TCaptureRegion;
begin
  Result := CreateCaptureRegion(ALeft, ATop, AWidth, AHeight);
end;

procedure CheckRoundTrip(const AWhat: string; const ARegion: TCaptureRegion);
var
  Back: TCaptureRegion;
begin
  Check(ParseRememberedDisplay(FormatRememberedDisplay(ARegion), Back),
    AWhat + ' could not be read back');
  Check((Back.Left = ARegion.Left) and (Back.Top = ARegion.Top) and
    (Back.Width = ARegion.Width) and (Back.Height = ARegion.Height),
    AWhat + ' came back as a different screen');
end;

procedure RunRoundTrip;
begin
  CheckRoundTrip('The primary screen', Region(0, 0, 1920, 1200));

  { The one this was written for: a 4K screen to the right of the primary and
    higher up, which is where the second screen of the machine this was built
    on actually sits. Its vertical position is negative, and a sign lost in
    the writing or the reading would aim the capture 290 points too low. }
  CheckRoundTrip('A screen above and right', Region(1920, -290, 3840, 2160));
  CheckRoundTrip('A screen left of the primary', Region(-1920, 0, 1920, 1080));
  CheckRoundTrip('A screen left and above', Region(-2560, -1440, 2560, 1440));
  WriteLn('Remembered and read back: OK');
end;

procedure RunRefusals;
var
  Parsed: TCaptureRegion;
begin
  { Everything that is not a line this wrote. A file half written, a file
    somebody opened in an editor, a file from a version that wrote something
    else - all of them have to be refused rather than half understood, because
    a half-understood rectangle is a capture aimed at nothing. }
  Check(not ParseRememberedDisplay('', Parsed),
    'An empty line was accepted');
  Check(not ParseRememberedDisplay('display ', Parsed),
    'A line with no screen in it was accepted');
  Check(not ParseRememberedDisplay('display 3840x2160', Parsed),
    'A line with no position was accepted');
  Check(not ParseRememberedDisplay('display 3840 at 1920,-290', Parsed),
    'A line with no height was accepted');
  Check(not ParseRememberedDisplay('display 3840x2160 at 1920', Parsed),
    'A line with half a position was accepted');
  Check(not ParseRememberedDisplay('monitor 3840x2160 at 1920,-290', Parsed),
    'A line this did not write was accepted');
  Check(not ParseRememberedDisplay('display AxB at C,D', Parsed),
    'A line of words was accepted');

  { A screen of no size matches nothing and means nothing. }
  Check(not ParseRememberedDisplay('display 0x0 at 0,0', Parsed),
    'A screen with no extent was accepted');
  Check(not ParseRememberedDisplay('display -1920x1080 at 0,0', Parsed),
    'A screen of negative width was accepted');

  { Surrounding space is what a text file acquires by being a text file. }
  Check(ParseRememberedDisplay('  display 1920x1200 at 0,0  ', Parsed),
    'A line with space around it was refused');
  WriteLn('Refusals: OK');
end;

procedure RunMatching;
var
  Attached: array of TCaptureRegion;
begin
  SetLength(Attached, 2);
  Attached[0] := Region(0, 0, 1920, 1200);
  Attached[1] := Region(1920, -290, 3840, 2160);

  Check(IndexOfRememberedDisplay(Attached, Region(0, 0, 1920, 1200)) = 0,
    'The primary screen was not matched');
  Check(IndexOfRememberedDisplay(Attached,
    Region(1920, -290, 3840, 2160)) = 1,
    'The second screen was not matched');

  { The case this exists for. The remembered screen has been unplugged, or the
    machine has been undocked: nothing matches, and the caller has to be told
    so rather than handed a plausible neighbour. }
  Check(IndexOfRememberedDisplay(Attached,
    Region(2560, 0, 2560, 1440)) < 0,
    'A screen that is not attached was matched to one that is');

  { Same screen, moved or re-resolved. It is a different rectangle, and
    capture is aimed by rectangle: matching it loosely would aim at part of
    one screen and part of another. }
  Check(IndexOfRememberedDisplay(Attached,
    Region(1920, 0, 3840, 2160)) < 0,
    'A screen that had moved was matched to where it used to be');
  Check(IndexOfRememberedDisplay(Attached,
    Region(1920, -290, 2560, 1440)) < 0,
    'A screen at a different resolution was matched');

  { No screens at all - which is what an empty list looks like before one has
    been found, and must not be an out-of-range read. }
  SetLength(Attached, 0);
  Check(IndexOfRememberedDisplay(Attached, Region(0, 0, 1920, 1200)) < 0,
    'A screen was matched against an empty list');
  WriteLn('Matching what is attached: OK');
end;

begin
  try
    RunRoundTrip;
    RunRefusals;
    RunMatching;
    WriteLn('LetsAssist display preference tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
