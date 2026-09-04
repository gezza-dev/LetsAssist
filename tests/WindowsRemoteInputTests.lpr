program WindowsRemoteInputTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistCaptureIntf,
  LetsAssistRemoteInputIntf,
  SysUtils,
  Windows,
  WindowsRemoteInputInjector;

type
  TCommandArray = array of TWindowsInputCommand;

  TMockWindowsInputSender = class(TInterfacedObject, IWindowsInputSender)
  public
    Commands: TCommandArray;
    procedure SendCommand(const ACommand: TWindowsInputCommand);
  end;

procedure TMockWindowsInputSender.SendCommand(
  const ACommand: TWindowsInputCommand);
var
  Index: SizeInt;
begin
  Index := Length(Commands);
  SetLength(Commands, Index + 1);
  Commands[Index] := ACommand;
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

{ Windows' own answer about where a key is, asked here rather than borrowed
  from the unit being tested. Two imports of the same function is the point:
  a test that called the code under test to find out what the code under test
  should say would agree with itself no matter what either of them did. }
function AskWindowsForTheScanCode(ACode, AMapType: Cardinal;
  ALayout: HKL): Cardinal; stdcall;
  external 'user32.dll' name 'MapVirtualKeyExW';

function AskWindowsForTheLayout(AThreadId: Cardinal): HKL; stdcall;
  external 'user32.dll' name 'GetKeyboardLayout';

procedure Run;
var
  Event: TRemoteInputEvent;
  Injector: IRemoteInputInjector;
  InjectorObject: TWindowsRemoteInputInjector;
  Extended: Boolean;
  Rejected: Boolean;
  ScanCode: Word;
  Sender: TMockWindowsInputSender;
  SenderInterface: IWindowsInputSender;
  TargetRegion: TCaptureRegion;
  VirtualRegion: TCaptureRegion;
  ExpectedX: LongInt;
  ExpectedY: LongInt;
begin
  Check(WindowsNativeInputSize = 40,
    'Windows INPUT ABI size is not 40 bytes on x64');
  Check(MapHidKeyboardUsage(7, 57, ScanCode, Extended) and
    (ScanCode = $3A) and not Extended,
    'HID Caps Lock mapping failed');
  Check(MapWindowsVirtualKeyToHid($14, ScanCode) and (ScanCode = 57),
    'Windows Caps Lock virtual-key mapping failed');
  Sender := TMockWindowsInputSender.Create;
  SenderInterface := Sender;
  InjectorObject := TWindowsRemoteInputInjector.Create(SenderInterface);
  Injector := InjectorObject;
  VirtualRegion := CreateCaptureRegion(-1920, 0, 3840, 1080);
  TargetRegion := CreateCaptureRegion(0, 0, 1920, 1080);
  MapNormalizedPointToVirtualDesktop(TargetRegion, VirtualRegion, 0, 0,
    ExpectedX, ExpectedY);
  Check((ExpectedX = 32776) and (ExpectedY = 0),
    'Secondary-monitor virtual-desktop origin mapping failed');
  MapNormalizedPointToVirtualDesktop(TargetRegion, VirtualRegion,
    High(Word), High(Word), ExpectedX, ExpectedY);
  Check((ExpectedX = High(Word)) and (ExpectedY = High(Word)),
    'Secondary-monitor virtual-desktop bottom-right mapping failed');
  TargetRegion := CreateCaptureRegion(GetSystemMetrics(SM_XVIRTUALSCREEN),
    GetSystemMetrics(SM_YVIRTUALSCREEN),
    GetSystemMetrics(SM_CXVIRTUALSCREEN),
    GetSystemMetrics(SM_CYVIRTUALSCREEN));
  InjectorObject.SetTargetRegion(TargetRegion);

  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerMove;
  Event.NormalizedX := High(Word);
  Event.NormalizedY := High(Word);
  Rejected := False;
  try
    Injector.Inject(Event);
  except
    on E: EWindowsRemoteInput do Rejected := True;
  end;
  Check(Rejected, 'Disabled injector accepted pointer input');

  Injector.SetEnabled(True);
  Injector.Inject(Event);
  Check((Length(Sender.Commands) = 1) and
    (Sender.Commands[0].X = High(Word)) and
    (Sender.Commands[0].Y = High(Word)) and
    (Sender.Commands[0].Flags = WINDOWS_MOUSEEVENTF_MOVE or
      WINDOWS_MOUSEEVENTF_ABSOLUTE or WINDOWS_MOUSEEVENTF_VIRTUALDESK),
    'Virtual-desktop absolute pointer mapping failed');

  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerButton;
  Event.Action := riaPress;
  Event.Button := rpbLeft;
  Injector.Inject(Event);

  Event := Default(TRemoteInputEvent);
  Event.Kind := riekKey;
  Event.Action := riaPress;
  Event.HidUsagePage := 7;
  Event.HidUsageId := 4;
  Injector.Inject(Event);
  Check((Sender.Commands[2].ScanCode = $1E) and
    (Sender.Commands[2].Flags = WINDOWS_KEYEVENTF_SCANCODE),
    'HID A key mapping failed');

  Injector.SetEnabled(False);
  Check(Length(Sender.Commands) = 5,
    'Disabling did not release held mouse and keyboard input');
  Check(Sender.Commands[3].Flags = WINDOWS_MOUSEEVENTF_LEFTUP,
    'Held mouse button release mapping failed');
  Check((Sender.Commands[4].Flags and WINDOWS_KEYEVENTF_KEYUP) <> 0,
    'Held keyboard release mapping failed');
  Check(not Injector.IsEnabled, 'Injector remained enabled');

  Injector := nil;
  InjectorObject := nil;
  SenderInterface := nil;
end;

{ Every key that can be sent must arrive as a key.

  The map used to cover the letters, the digits and a short list of control
  keys, and dropped everything else without a word - which on a European
  keyboard is the punctuation, the symbols, the numeric keypad and, because
  they sit on the OEM keys, the accented letters. Somebody typing on the
  assisted machine got `nano` and not `l'ho fatto`.

  Two things are checked here and the second is the one that bites. Every
  virtual key this half is willing to send must be understood by the half
  that receives it, or the session raises on a keystroke. And the numeric
  keypad shares its scan codes with the navigation block, distinguished only
  by the extended flag - so a keypad `1` and an `End` must not come out the
  same, which merging the two ranges would quietly do. }
procedure RunKeyboardCoverage;
var
  Extended: Boolean;
  Key: Word;
  ScanCode: Word;
  Usage: Word;

  procedure CheckKey(AVirtualKey: Word; const AWhat: string);
  var
    KeyExtended: Boolean;
    KeyScan: Word;
    KeyUsage: Word;
  begin
    Check(MapWindowsVirtualKeyToHid(AVirtualKey, KeyUsage),
      AWhat + ' is not sent at all');
    Check(MapHidKeyboardUsage(7, KeyUsage, KeyScan, KeyExtended),
      AWhat + ' is sent but not understood on the other side');
    Check(KeyScan <> 0, AWhat + ' maps to no scan code');
  end;

  { Two keys that share a scan code and are separated only by the extended
    flag must not arrive as the same key. }
  procedure CheckDistinct(ALeft, ARight: Word; const ALeftName,
    ARightName: string);
  var
    LeftUsage: Word;
    RightUsage: Word;
  begin
    Check(MapWindowsVirtualKeyToHid(ALeft, LeftUsage),
      ALeftName + ' is not sent at all');
    Check(MapWindowsVirtualKeyToHid(ARight, RightUsage),
      ARightName + ' is not sent at all');
    Check(LeftUsage <> RightUsage,
      ALeftName + ' and ' + ARightName + ' arrive as the same key');
  end;

begin
  { The characters the user could not type. Named by the key's position on a
    US keyboard, which is what Windows names them by; on an Italian layout
    these same positions carry the accented letters. }
  CheckKey($BD, 'The minus key');
  CheckKey($BB, 'The equals key');
  CheckKey($DB, 'The left bracket key');
  CheckKey($DD, 'The right bracket key');
  CheckKey($DC, 'The backslash key');
  CheckKey($BA, 'The semicolon key');
  CheckKey($DE, 'The apostrophe key');
  CheckKey($C0, 'The grave key');
  CheckKey($BC, 'The comma key');
  CheckKey($BE, 'The full stop key');
  CheckKey($BF, 'The slash key');
  CheckKey($E2, 'The key European keyboards have beside the left shift');

  { AltGr, which is left Control plus right Alt. Without the right-hand Alt
    the third level of a European layout is unreachable. }
  CheckKey($A5, 'The right Alt key');
  CheckKey($A3, 'The right Control key');
  CheckKey($A1, 'The right Shift key');
  CheckKey($A4, 'The left Alt key');
  CheckKey($A2, 'The left Control key');
  CheckKey($A0, 'The left Shift key');
  CheckKey($5D, 'The menu key');

  { The numeric keypad. }
  CheckKey($90, 'Num Lock');
  CheckKey($6F, 'The keypad divide key');
  CheckKey($6A, 'The keypad multiply key');
  CheckKey($6D, 'The keypad minus key');
  CheckKey($6B, 'The keypad plus key');
  CheckKey($6E, 'The keypad decimal key');
  for Key := $60 to $69 do
    CheckKey(Key, Format('Keypad digit %d', [Key - $60]));

  { And the whole range, so that a key added to one half and forgotten in the
    other is caught here rather than by a session raising on a keystroke. }
  for Key := 0 to $FF do
    if MapWindowsVirtualKeyToHid(Key, Usage) then
      Check(MapHidKeyboardUsage(7, Usage, ScanCode, Extended),
        Format('Virtual key $%.2x is sent as usage %d, which the receiving ' +
          'half does not understand', [Key, Usage]));

  { The keypad digits against the navigation keys they share scan codes with.
    Usage 89 is keypad 1 and usage 77 is End; both are scan code $4F, and the
    only thing that keeps them apart is the extended flag. }
  Check(MapHidKeyboardUsage(7, 89, ScanCode, Extended) and
    (ScanCode = $4F) and not Extended,
    'Keypad 1 did not map to an unextended $4F');
  Check(MapHidKeyboardUsage(7, 77, ScanCode, Extended) and
    (ScanCode = $4F) and Extended,
    'End did not map to an extended $4F');

  { And the same distinction made by the half that sends, which is where it
    was actually lost. Windows is asked where a key is, and for the
    navigation cluster it answers with the keypad position and no extended
    prefix - so `End` arrived on the assisted machine as a keypad `1` until
    the cluster was named. The pairs below are the ones that collide. }
  CheckDistinct($23, $61, 'End', 'keypad 1');
  CheckDistinct($2D, $60, 'Insert', 'keypad 0');
  CheckDistinct($24, $67, 'Home', 'keypad 7');
  CheckDistinct($21, $69, 'Page Up', 'keypad 9');
  CheckDistinct($22, $63, 'Page Down', 'keypad 3');
  CheckDistinct($2E, $6E, 'Delete', 'the keypad decimal point');
  CheckDistinct($25, $64, 'Left', 'keypad 4');
  CheckDistinct($26, $68, 'Up', 'keypad 8');
  CheckDistinct($27, $66, 'Right', 'keypad 6');
  CheckDistinct($28, $62, 'Down', 'keypad 2');

  { AltGr against the left Alt. Same scan code, and only the extended flag
    between them - and the whole third level of a European layout on the
    other side of it. }
  CheckDistinct($A5, $A4, 'The right Alt', 'the left Alt');
  CheckDistinct($A3, $A2, 'The right Control', 'the left Control');

  { Pause is deliberately absent from both halves: Windows sends it as a
    two-part sequence that a single scan code cannot express. A key that
    types the wrong thing would be worse than one that does nothing. }
  Check(not MapWindowsVirtualKeyToHid($13, Usage),
    'Pause is sent despite having no scan code that can express it');

  { There is deliberately no check that each usage is claimed by one key
    only. It was here while the map was written by hand, where a second
    claimant meant a typo; it stopped being a truth once Windows is the one
    saying where a key is. Several virtual keys name one physical key and are
    right to: the keypad `5` is VK_NUMPAD5 with Num Lock on and VK_CLEAR
    without it, and the undifferentiated modifiers resolve to a side. What
    matters is the pairs that must stay apart, which are checked above by
    name. }
  WriteLn('Keyboard coverage: OK');
end;

{ Where we say a key is, against where Windows says it is.

  This began as a throwaway probe. The map from virtual key to position had
  been written out by hand from an American keyboard, and on an Italian one it
  was wrong in nine places: the OEM virtual keys are not positional, Windows
  assigns them per layout, and a table cannot know that. Nobody found this by
  reading the table - it was found by writing a program that asked Windows the
  same question and printed the disagreements. The program was thrown away.
  This is that program, kept.

  It is not a check that Windows agrees with itself, though the sending half
  now does ask Windows. It walks the whole road a keystroke actually takes -
  virtual key, HID usage on the wire, scan code on the other side - and
  compares where it arrives with where Windows said it should. A table
  reintroduced anywhere along it, or a usage whose two halves stop agreeing,
  lands here. So does the quieter kind of fault: a key silently dropped
  because one half knows a position the other does not.

  Three keys deviate on purpose, and the deviations are named rather than
  tolerated - a deviation that is not one of these three is a failure, which
  is what keeps the list from growing by accident. }
procedure RunKeyPositionsAgreeWithWindows;
const
  MAPVK_VK_TO_VSC_EX = 4;
var
  Compared: Integer;
  Key: Word;
  Layout: HKL;
  Mapped: Cardinal;
  OurExtended: Boolean;
  OurScan: Word;
  Sent: Boolean;
  Unclaimed: Word;
  Usage: Word;
  What: string;
  WindowsExtended: Boolean;
  WindowsScan: Word;

  { The cluster above the arrow keys, plus the keypad divide. These share
    their scan codes with the numeric keypad and are told apart from it only
    by the extended prefix - which Windows does not set here, though it sets
    it for the right-hand modifiers. Naming them is a correction applied on
    top of Windows' answer, and it is about positions on a keyboard rather
    than about any layout, which is why it is allowed to be a list. }
  function IsTheNavigationCluster(AKey: Word): Boolean;
  begin
    Result := ((AKey >= $21) and (AKey <= $28)) or (AKey = $2D) or
      (AKey = $2E) or (AKey = $6F);
  end;

begin
  Layout := AskWindowsForTheLayout(0);
  Compared := 0;
  for Key := 0 to $FF do
  begin
    What := Format('Virtual key $%.2x', [Key]);
    Mapped := AskWindowsForTheScanCode(Key, MAPVK_VK_TO_VSC_EX, Layout);
    Sent := MapWindowsVirtualKeyToHid(Key, Usage);
    if Sent then
      Check(MapHidKeyboardUsage(7, Usage, OurScan, OurExtended),
        What + ' is sent as a usage the receiving half cannot place');

    { Pause, refused outright. Windows answers $1D for it, which is the left
      Control key, and a key that types the wrong thing is worse than one
      that does nothing. }
    if Key = $13 then
    begin
      Check(not Sent, 'Pause is sent, although the only position Windows ' +
        'offers for it belongs to another key');
      Continue;
    end;

    { Print Screen, corrected. Windows answers with the SysRq position; what
      actually produces a Print Screen is the extended $37. }
    if Key = $2C then
    begin
      Check(Sent and (Usage = 70), 'Print Screen is not sent as its usage');
      Check((OurScan = $37) and OurExtended,
        'Print Screen is not sent as the extended $37 that produces it');
      Continue;
    end;

    { A key this layout does not have. Windows says so by answering nothing,
      and so must we - a map that still has an opinion here is a map that
      stopped asking. }
    if Mapped = 0 then
    begin
      Check(not Sent, What + ' is sent although this layout has no such key');
      Continue;
    end;

    WindowsScan := Word(Mapped and $FF);
    WindowsExtended := ((Mapped shr 8) and $FF) = $E0;

    if IsTheNavigationCluster(Key) then
    begin
      Check(Sent, What + ' is in the navigation cluster and is not sent');
      Check(OurScan = WindowsScan, Format('%s is sent at scan code $%.2x, ' +
        'but Windows puts it at $%.2x', [What, OurScan, WindowsScan]));
      Check(OurExtended, What + ' is in the navigation cluster and is sent ' +
        'without the extended prefix, so it arrives as a keypad key');
      Inc(Compared);
      Continue;
    end;

    { Everything else, which is nearly the whole keyboard: what we send must
      be the position Windows named, prefix included. }
    if Sent then
    begin
      Check(OurScan = WindowsScan, Format('%s is sent at scan code $%.2x, ' +
        'but Windows puts it at $%.2x', [What, OurScan, WindowsScan]));
      Check(OurExtended = WindowsExtended, Format('%s and Windows disagree ' +
        'about the extended prefix on scan code $%.2x',
        [What, WindowsScan]));
      Inc(Compared);
    end
    else
      { Not sent, and the only honest reason is that the receiving half has
        no usage for the position Windows named. Anything else is a key
        quietly lost. }
      Check(not MapWindowsScanCodeToHid(WindowsScan, WindowsExtended,
        Unclaimed), Format('%s sits at a position the receiving half knows ' +
        '(usage %d) and is not sent at all', [What, Unclaimed]));
  end;

  { A probe that compares nothing passes, so the count is checked too. An
    Italian layout gives 106 and an American one gives one fewer, having no
    key beside the left shift; the floor is set well below both, because its
    job is to catch a walk that stopped early rather than to pin a number
    that belongs to a keyboard rather than to the code. }
  Check(Compared >= 90, Format('Only %d key positions were compared ' +
    'against Windows, which is too few to have seen a keyboard', [Compared]));
  WriteLn(Format('Key positions agree with Windows: OK (%d compared on ' +
    'layout $%.8x)', [Compared, PtrUInt(Layout)]));
end;

{ Which road a keystroke takes.

  A position is right for a command and wrong for a character; two machines on
  different layouts need both answers, and this is the rule that picks. It is
  worth testing on its own because both ways of getting it wrong are silent:
  a key wrongly called text sends nothing when it produces no character, and a
  character wrongly called a key arrives as whatever that position means on
  somebody else's alphabet. }
procedure RunTextRouting;

  procedure CheckText(AKey: Word; ACtrl, AAlt: Boolean; const AWhat: string);
  begin
    Check(RemoteKeystrokeIsText(AKey, ACtrl, AAlt),
      AWhat + ' should travel as the character it produced');
  end;

  procedure CheckKeyPosition(AKey: Word; ACtrl, AAlt: Boolean;
    const AWhat: string);
  begin
    Check(not RemoteKeystrokeIsText(AKey, ACtrl, AAlt),
      AWhat + ' should travel as a position');
  end;

begin
  { Text, with no modifier and with Shift - which is not a modifier for this
    purpose, because the layout has already applied it. }
  CheckText(Ord('A'), False, False, 'A letter');
  CheckText(Ord('1'), False, False, 'A digit');
  CheckText($20, False, False, 'Space');
  CheckText($BA, False, False, 'A punctuation key');
  CheckText($E2, False, False, 'The key beside the left shift');
  CheckText($61, False, False, 'A keypad digit');

  { AltGr. Windows reports it as Control and Alt together, and the third level
    of a European layout is behind it - the at sign, the hash, the brackets.
    This is the case a simpler rule would have broken. }
  CheckText(Ord('Q'), True, True, 'AltGr and a letter');
  CheckText($BA, True, True, 'AltGr and a punctuation key');

  { Shortcuts. Either modifier alone means a command, and a command has to
    land on the same command at the other end. }
  CheckKeyPosition(Ord('C'), True, False, 'Control and a letter');
  CheckKeyPosition(Ord('Z'), True, False, 'Control and Z');
  CheckKeyPosition(Ord('F'), False, True, 'Alt and a letter');
  CheckKeyPosition($73, False, True, 'Alt and F4');

  { Never text, whatever is held. These do something rather than write
    something. }
  CheckKeyPosition($0D, False, False, 'Return');
  CheckKeyPosition($08, False, False, 'Backspace');
  CheckKeyPosition($09, False, False, 'Tab');
  CheckKeyPosition($1B, False, False, 'Escape');
  CheckKeyPosition($2E, False, False, 'Delete');
  CheckKeyPosition($2D, False, False, 'Insert');
  CheckKeyPosition($24, False, False, 'Home');
  CheckKeyPosition($23, False, False, 'End');
  CheckKeyPosition($25, False, False, 'The left arrow');
  CheckKeyPosition($28, False, False, 'The down arrow');
  CheckKeyPosition($70, False, False, 'F1');
  CheckKeyPosition($87, False, False, 'F24');
  CheckKeyPosition($10, False, False, 'Shift');
  CheckKeyPosition($11, False, False, 'Control');
  CheckKeyPosition($12, False, False, 'Alt');
  CheckKeyPosition($14, False, False, 'Caps Lock');
  CheckKeyPosition($90, False, False, 'Num Lock');
  CheckKeyPosition($5B, False, False, 'The Windows key');
  CheckKeyPosition($5D, False, False, 'The menu key');
  WriteLn('Text routing: OK');
end;

{ A character injected as a character.

  KEYEVENTF_UNICODE puts the character where a scan code would go and leaves
  the virtual key empty, and Windows delivers it without consulting a layout -
  which is the whole point, because the person typing is on their own
  keyboard.

  The order of a surrogate pair is what this really guards. A character beyond
  the basic plane is two halves that mean nothing apart, and Windows assembles
  them from consecutive inputs: both downs, then both ups. Sending down and up
  for each half in turn splits the pair, and such a character arrives as two
  question marks. }
procedure RunTextInjection;
var
  Event: TRemoteInputEvent;
  Injector: IRemoteInputInjector;
  Sender: TMockWindowsInputSender;
  SenderInterface: IWindowsInputSender;
begin
  Sender := TMockWindowsInputSender.Create;
  SenderInterface := Sender;
  Injector := TWindowsRemoteInputInjector.Create(SenderInterface);
  try
    Injector.SetEnabled(True);

    Event := Default(TRemoteInputEvent);
    Event.Kind := riekText;
    Event.CodePoint := $E0;
    Injector.Inject(Event);
    Check(Length(Sender.Commands) = 2,
      'A character was not injected as one down and one up');
    Check((Sender.Commands[0].ScanCode = $E0) and
      (Sender.Commands[0].Flags = WINDOWS_KEYEVENTF_UNICODE),
      'A character was not injected as Unicode');
    Check((Sender.Commands[1].ScanCode = $E0) and
      ((Sender.Commands[1].Flags and WINDOWS_KEYEVENTF_KEYUP) <> 0),
      'A character was not released');

    { And nothing is held. A character was neither pressed nor released, so
      revoking control has nothing to let go of - if it did, the release
      below would appear. }
    Sender.Commands := nil;
    Injector.SetEnabled(False);
    Check(Length(Sender.Commands) = 0,
      'A character left something held for revocation to release');

    { The surrogate pair, in the order that works. }
    Injector.SetEnabled(True);
    Sender.Commands := nil;
    Event := Default(TRemoteInputEvent);
    Event.Kind := riekText;
    Event.CodePoint := $1F600;
    Injector.Inject(Event);
    Check(Length(Sender.Commands) = 4,
      'A character beyond the basic plane was not injected as two halves');
    Check((Sender.Commands[0].ScanCode = $D83D) and
      (Sender.Commands[1].ScanCode = $DE00),
      'The surrogate halves are wrong or out of order');
    Check(((Sender.Commands[0].Flags and WINDOWS_KEYEVENTF_KEYUP) = 0) and
      ((Sender.Commands[1].Flags and WINDOWS_KEYEVENTF_KEYUP) = 0),
      'The two halves were not both sent as presses first');
    Check(((Sender.Commands[2].Flags and WINDOWS_KEYEVENTF_KEYUP) <> 0) and
      ((Sender.Commands[3].Flags and WINDOWS_KEYEVENTF_KEYUP) <> 0),
      'The two releases did not follow the two presses');
    Injector.SetEnabled(False);
  finally
    Injector := nil;
    SenderInterface := nil;
  end;
  WriteLn('Text injection: OK');
end;

begin
  try
    Run;
    RunKeyboardCoverage;
    RunKeyPositionsAgreeWithWindows;
    RunTextRouting;
    RunTextInjection;
    WriteLn('LetsAssist Windows remote input mapping tests: OK (no input injected)');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
