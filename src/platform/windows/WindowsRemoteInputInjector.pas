unit WindowsRemoteInputInjector;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistRemoteInputIntf,
  SysUtils;

const
  WINDOWS_INPUT_MOUSE = 0;
  WINDOWS_INPUT_KEYBOARD = 1;
  WINDOWS_MOUSEEVENTF_MOVE = $0001;
  WINDOWS_MOUSEEVENTF_LEFTDOWN = $0002;
  WINDOWS_MOUSEEVENTF_LEFTUP = $0004;
  WINDOWS_MOUSEEVENTF_RIGHTDOWN = $0008;
  WINDOWS_MOUSEEVENTF_RIGHTUP = $0010;
  WINDOWS_MOUSEEVENTF_MIDDLEDOWN = $0020;
  WINDOWS_MOUSEEVENTF_MIDDLEUP = $0040;
  WINDOWS_MOUSEEVENTF_XDOWN = $0080;
  WINDOWS_MOUSEEVENTF_XUP = $0100;
  WINDOWS_MOUSEEVENTF_WHEEL = $0800;
  WINDOWS_MOUSEEVENTF_VIRTUALDESK = $4000;
  WINDOWS_MOUSEEVENTF_ABSOLUTE = $8000;
  WINDOWS_KEYEVENTF_EXTENDEDKEY = $0001;
  WINDOWS_KEYEVENTF_KEYUP = $0002;
  WINDOWS_KEYEVENTF_SCANCODE = $0008;
  { The character goes where the scan code would, and Windows delivers it
    without consulting any layout. }
  WINDOWS_KEYEVENTF_UNICODE = $0004;

type
  TWindowsInputCommandKind = (
    wickMouse,
    wickKeyboard
  );

  TWindowsInputCommand = record
    Kind: TWindowsInputCommandKind;
    X: LongInt;
    Y: LongInt;
    Data: Cardinal;
    Flags: Cardinal;
    ScanCode: Word;
  end;

  IWindowsInputSender = interface
    ['{EEA3C640-1983-4538-B9BB-D9F8493B82FE}']
    procedure SendCommand(const ACommand: TWindowsInputCommand);
  end;

  EWindowsRemoteInput = class(Exception);

  TWindowsSendInputSender = class(TInterfacedObject, IWindowsInputSender)
  public
    procedure SendCommand(const ACommand: TWindowsInputCommand);
  end;

  TWindowsRemoteInputInjector = class(TInterfacedObject, IRemoteInputInjector)
  private
    type
      THeldKey = record
        UsagePage: Word;
        UsageId: Word;
        ScanCode: Word;
        Extended: Boolean;
      end;
  private
    FEnabled: Boolean;
    FHeldButtons: set of TRemotePointerButton;
    FHeldKeys: array of THeldKey;
    FLock: TRTLCriticalSection;
    FSender: IWindowsInputSender;
    FTargetRegion: TCaptureRegion;
    procedure ReleaseHeldInput;
    procedure SendText(ACodePoint: Cardinal);
  public
    constructor Create(const ASender: IWindowsInputSender);
    destructor Destroy; override;
    procedure SetEnabled(AEnabled: Boolean);
    function IsEnabled: Boolean;
    procedure SetTargetRegion(const ARegion: TCaptureRegion);
    procedure Inject(const AEvent: TRemoteInputEvent);
  end;

function MapHidKeyboardUsage(AUsagePage, AUsageId: Word;
  out AScanCode: Word; out AExtended: Boolean): Boolean;
function MapWindowsVirtualKeyToHid(AKey: Word; out AUsageId: Word): Boolean;
{ The position a scan code names, as a HID usage.

  Derived from MapHidKeyboardUsage by searching it rather than written out a
  second time, so the two can never drift apart. }
function MapWindowsScanCodeToHid(AScanCode: Word; AExtended: Boolean;
  out AUsageId: Word): Boolean;
{ Turns the undifferentiated VK_SHIFT, VK_CONTROL and VK_MENU a key handler
  is given into the side that is actually down. Needed for AltGr, which
  Windows reports as left Control plus right Alt. }
function ResolveWindowsModifierSide(AKey: Word): Word;
{ Whether a keystroke should travel as the character it produced rather than
  as the key that produced it.

  Two machines on different layouts need both answers, for different keys. A
  position is right for Ctrl+Z, which is a command and must land on the same
  command; a character is right for `ò`, which is text and must arrive as
  what was typed. Sending everything as a position gave the person typing
  somebody else's alphabet.

  This decides by classifying the key rather than by predicting what it will
  produce. Asking Windows what a keystroke would produce means ToUnicodeEx,
  which consumes pending dead-key state as a side effect - a subtle fault
  introduced into exactly the area being repaired. Classifying is enough: a
  key that is never text is never text, and for the rest the character path
  simply carries whatever the layout composed, including nothing at all while
  a dead key waits for its partner.

  Ctrl or Alt alone marks a shortcut. Both together do not: that is how
  Windows reports AltGr, and the third level of a European layout - the at
  sign, the hash, the square brackets - is reached with it. }
function RemoteKeystrokeIsText(AKey: Word; ACtrlHeld,
  AAltHeld: Boolean): Boolean;
function WindowsNativeInputSize: SizeInt;
procedure MapNormalizedPointToVirtualDesktop(const ATargetRegion,
  AVirtualDesktop: TCaptureRegion; ANormalizedX, ANormalizedY: Word;
  out AX, AY: LongInt);

implementation

uses
  LetsAssistInputProtocol,
  Windows;

type
  TNativeMouseInput = record
    X: LongInt;
    Y: LongInt;
    MouseData: Cardinal;
    Flags: Cardinal;
    Time: Cardinal;
    ExtraInfo: QWord;
  end;

  TNativeKeyboardInput = record
    VirtualKey: Word;
    ScanCode: Word;
    Flags: Cardinal;
    Time: Cardinal;
    ExtraInfo: QWord;
  end;

  TNativeInput = record
    InputType: Cardinal;
    Reserved: Cardinal;
    case Byte of
      0: (Mouse: TNativeMouseInput);
      1: (Keyboard: TNativeKeyboardInput);
  end;

function NativeSendInput(AInputCount: Cardinal; AInputs: Pointer;
  AInputSize: Integer): Cardinal; stdcall; external 'user32.dll' name 'SendInput';

function NativeMapVirtualKeyEx(ACode, AMapType: Cardinal;
  ALayout: HKL): Cardinal; stdcall;
  external 'user32.dll' name 'MapVirtualKeyExW';

function NativeGetKeyboardLayout(AThreadId: Cardinal): HKL; stdcall;
  external 'user32.dll' name 'GetKeyboardLayout';

const
  { MAPVK_VK_TO_VSC_EX. The plain form drops the extended prefix, which is the
    only thing separating an arrow key from a keypad digit. }
  MAPVK_VK_TO_VSC_EXTENDED = 4;

{ A key on the technician's keyboard, as a position on a keyboard.

  Windows is asked where the key is, rather than a table here guessing. That
  is the correction: the OEM virtual keys - the punctuation, and every
  accented letter of a European layout - are not positional. Windows assigns
  them per layout, so VK_OEM_1 is the key beside L on an American keyboard and
  the key beside P on an Italian one. A table written from the American
  assignment sent the wrong position for nine keys: pressing the key marked
  `e` grave produced `o` grave on the assisted machine, and the whole
  punctuation row was displaced. The keyboard felt like somebody else's,
  because it was.

  What travels is still a position, not a character. HID usage 51 is "the key
  between L and Return", which is `;` on a US layout and something else on
  another; the character that appears is decided by the layout of the machine
  being assisted, which is the same answer a real keyboard plugged into that
  machine would give. Two peers on different layouts therefore disagree about
  what a key produces, and that is the model rather than a defect in it. }
function MapWindowsVirtualKeyToHid(AKey: Word; out AUsageId: Word): Boolean;
const
  WVK_PAUSE = $13;
  WVK_PRIOR = $21;
  WVK_DOWN = $28;
  WVK_SNAPSHOT = $2C;
  WVK_INSERT = $2D;
  WVK_DELETE = $2E;
  WVK_DIVIDE = $6F;
var
  Extended: Boolean;
  Mapped: Cardinal;
  ScanCode: Word;
begin
  AUsageId := 0;
  case AKey of
    { Pause is sent by Windows as a two-part sequence that a single scan code
      cannot express, and asking about it gives $1D - which is left Control.
      Left unsupported deliberately: a key that types the wrong thing is
      worse than one that does nothing. }
    WVK_PAUSE:
      Exit(False);
    { Print Screen is the other key whose answer cannot be injected back.
      Windows reports the SysRq position; what actually produces a Print
      Screen is the extended $37. }
    WVK_SNAPSHOT:
      begin
        AUsageId := 70;
        Exit(True);
      end;
  end;
  Mapped := NativeMapVirtualKeyEx(AKey, MAPVK_VK_TO_VSC_EXTENDED,
    NativeGetKeyboardLayout(0));
  if Mapped = 0 then
    Exit(False);
  ScanCode := Word(Mapped and $FF);
  Extended := ((Mapped shr 8) and $FF) = $E0;
  { The navigation cluster has to be named, because Windows will not name it.

    It shares its scan codes with the numeric keypad and is separated from it
    only by the extended prefix - and MapVirtualKeyEx returns the keypad
    answer for both, with no prefix. It does set the prefix for the right-hand
    modifiers and the Windows keys, which is what makes the omission easy to
    miss: asking Windows appeared to work, and `End` arrived on the assisted
    machine as a keypad `1`.

    This list is about positions on a keyboard, not about a layout, so naming
    it here is not the mistake that naming the OEM keys was. }
  case AKey of
    WVK_PRIOR..WVK_DOWN, WVK_INSERT, WVK_DELETE, WVK_DIVIDE:
      Extended := True;
  end;
  Result := MapWindowsScanCodeToHid(ScanCode, Extended, AUsageId);
end;

{ The inverse of MapHidKeyboardUsage, found by searching it.

  Written this way on purpose. A second table would be a second thing to keep
  right, and the first one had already been wrong in nine places without
  anybody noticing; an inverse that is computed cannot disagree with what it
  is the inverse of. The range is small and this is called once per
  keystroke. }
function MapWindowsScanCodeToHid(AScanCode: Word; AExtended: Boolean;
  out AUsageId: Word): Boolean;
var
  Candidate: Word;
  CandidateExtended: Boolean;
  CandidateScan: Word;
begin
  AUsageId := 0;
  Result := False;
  if AScanCode = 0 then
    Exit;
  for Candidate := 1 to 255 do
    if MapHidKeyboardUsage(7, Candidate, CandidateScan, CandidateExtended) and
      (CandidateScan = AScanCode) and (CandidateExtended = AExtended) then
    begin
      AUsageId := Candidate;
      Exit(True);
    end;
end;

function RemoteKeystrokeIsText(AKey: Word; ACtrlHeld,
  AAltHeld: Boolean): Boolean;
begin
  { Ctrl or Alt, but not both. Both is AltGr, which composes text. }
  if ACtrlHeld <> AAltHeld then
    Exit(False);
  case AKey of
    { Never text, whatever the layout says. The editing and navigation keys
      do something rather than write something, the modifiers and locks are
      not keystrokes in their own right, and the function keys are commands.
      Space is deliberately not here: it writes a space. }
    $08,                { Backspace }
    $09,                { Tab }
    $0D,                { Return }
    $10..$14,           { Shift, Control, Alt, Pause, Caps Lock }
    $1B,                { Escape }
    $21..$28,           { Page Up, Page Down, End, Home, and the arrows }
    $2C..$2E,           { Print Screen, Insert, Delete }
    $5B..$5D,           { the two Windows keys and the menu key }
    $70..$87,           { F1 to F24 }
    $90, $91:           { Num Lock, Scroll Lock }
      Result := False;
  else
    Result := True;
  end;
end;

{ Which of the two keys it was.

  Windows hands a key handler the undifferentiated VK_SHIFT, VK_CONTROL or
  VK_MENU, and the difference between the two sides is not decoration: AltGr
  is left Control plus *right* Alt, and a European layout's third level is
  unreachable without it. The specific key state says which one is down. }
function ResolveWindowsModifierSide(AKey: Word): Word;
const
  WVK_SHIFT = $10;
  WVK_CONTROL = $11;
  WVK_MENU = $12;
  WVK_LSHIFT = $A0;
  WVK_RSHIFT = $A1;
  WVK_LCONTROL = $A2;
  WVK_RCONTROL = $A3;
  WVK_LMENU = $A4;
  WVK_RMENU = $A5;

  function Down(AVirtualKey: Integer): Boolean;
  begin
    Result := (GetKeyState(AVirtualKey) and $8000) <> 0;
  end;

begin
  Result := AKey;
  case AKey of
    WVK_SHIFT:
      if Down(WVK_RSHIFT) and not Down(WVK_LSHIFT) then
        Result := WVK_RSHIFT
      else
        Result := WVK_LSHIFT;
    WVK_CONTROL:
      if Down(WVK_RCONTROL) and not Down(WVK_LCONTROL) then
        Result := WVK_RCONTROL
      else
        Result := WVK_LCONTROL;
    WVK_MENU:
      if Down(WVK_RMENU) and not Down(WVK_LMENU) then
        Result := WVK_RMENU
      else
        Result := WVK_LMENU;
  end;
end;

function MapHidKeyboardUsage(AUsagePage, AUsageId: Word;
  out AScanCode: Word; out AExtended: Boolean): Boolean;
const
  LETTER_SCANS: array[4..29] of Word = (
    $1E, $30, $2E, $20, $12, $21, $22, $23, $17, $24, $25, $26, $32,
    $31, $18, $19, $10, $13, $1F, $14, $16, $2F, $11, $2D, $15, $2C);
  NUMBER_SCANS: array[30..39] of Word =
    ($02, $03, $04, $05, $06, $07, $08, $09, $0A, $0B);
begin
  AScanCode := 0;
  AExtended := False;
  if AUsagePage <> 7 then
    Exit(False);
  if AUsageId in [4..29] then
    AScanCode := LETTER_SCANS[AUsageId]
  else if AUsageId in [30..39] then
    AScanCode := NUMBER_SCANS[AUsageId]
  else
    case AUsageId of
      40: AScanCode := $1C;
      41: AScanCode := $01;
      42: AScanCode := $0E;
      43: AScanCode := $0F;
      44: AScanCode := $39;
      57: AScanCode := $3A;
      58..67: AScanCode := $3B + (AUsageId - 58);
      68: AScanCode := $57;
      69: AScanCode := $58;
      { The punctuation row, matching usages 45 to 56 on the way out. Set 1
        scan codes, which is what SendInput is being given. }
      45: AScanCode := $0C;
      46: AScanCode := $0D;
      47: AScanCode := $1A;
      48: AScanCode := $1B;
      49: AScanCode := $2B;
      { Usage 50 is the non-US `#` and `~`, which sits at the same position as
        49 on the keyboards that have it. }
      50: AScanCode := $2B;
      51: AScanCode := $27;
      52: AScanCode := $28;
      53: AScanCode := $29;
      54: AScanCode := $33;
      55: AScanCode := $34;
      56: AScanCode := $35;
      70: begin AScanCode := $37; AExtended := True; end;
      71: AScanCode := $46;
      73: begin AScanCode := $52; AExtended := True; end;
      74: begin AScanCode := $47; AExtended := True; end;
      75: begin AScanCode := $49; AExtended := True; end;
      76: begin AScanCode := $53; AExtended := True; end;
      77: begin AScanCode := $4F; AExtended := True; end;
      78: begin AScanCode := $51; AExtended := True; end;
      79: begin AScanCode := $4D; AExtended := True; end;
      80: begin AScanCode := $4B; AExtended := True; end;
      81: begin AScanCode := $50; AExtended := True; end;
      82: begin AScanCode := $48; AExtended := True; end;
      { The numeric keypad. Its digits share their scan codes with the
        navigation block above and are told apart by the extended flag being
        absent here - which is why the two ranges must never be merged. }
      83: AScanCode := $45;
      84: begin AScanCode := $35; AExtended := True; end;
      85: AScanCode := $37;
      86: AScanCode := $4A;
      87: AScanCode := $4E;
      88: begin AScanCode := $1C; AExtended := True; end;
      89: AScanCode := $4F;
      90: AScanCode := $50;
      91: AScanCode := $51;
      92: AScanCode := $4B;
      93: AScanCode := $4C;
      94: AScanCode := $4D;
      95: AScanCode := $47;
      96: AScanCode := $48;
      97: AScanCode := $49;
      98: AScanCode := $52;
      99: AScanCode := $53;
      { The key European keyboards have beside the left shift, and the menu
        key beside the right control. }
      100: AScanCode := $56;
      101: begin AScanCode := $5D; AExtended := True; end;
      224: AScanCode := $1D;
      225: AScanCode := $2A;
      226: AScanCode := $38;
      227: begin AScanCode := $5B; AExtended := True; end;
      228: begin AScanCode := $1D; AExtended := True; end;
      229: AScanCode := $36;
      230: begin AScanCode := $38; AExtended := True; end;
      231: begin AScanCode := $5C; AExtended := True; end;
    else
      Exit(False);
    end;
  Result := True;
end;

procedure TWindowsSendInputSender.SendCommand(
  const ACommand: TWindowsInputCommand);
var
  Native: TNativeInput;
begin
  Native := Default(TNativeInput);
  case ACommand.Kind of
    wickMouse:
      begin
        Native.InputType := WINDOWS_INPUT_MOUSE;
        Native.Mouse.X := ACommand.X;
        Native.Mouse.Y := ACommand.Y;
        Native.Mouse.MouseData := ACommand.Data;
        Native.Mouse.Flags := ACommand.Flags;
      end;
    wickKeyboard:
      begin
        Native.InputType := WINDOWS_INPUT_KEYBOARD;
        Native.Keyboard.ScanCode := ACommand.ScanCode;
        Native.Keyboard.Flags := ACommand.Flags;
      end;
  end;
  if NativeSendInput(1, @Native, SizeOf(Native)) <> 1 then
    RaiseLastOSError;
end;

function WindowsNativeInputSize: SizeInt;
begin
  Result := SizeOf(TNativeInput);
end;

procedure MapNormalizedPointToVirtualDesktop(const ATargetRegion,
  AVirtualDesktop: TCaptureRegion; ANormalizedX, ANormalizedY: Word;
  out AX, AY: LongInt);
var
  PixelX: Int64;
  PixelY: Int64;
begin
  ValidateCaptureRegion(ATargetRegion);
  ValidateCaptureRegion(AVirtualDesktop);
  PixelX := ATargetRegion.Left +
    (Int64(ANormalizedX) * (ATargetRegion.Width - 1) div High(Word));
  PixelY := ATargetRegion.Top +
    (Int64(ANormalizedY) * (ATargetRegion.Height - 1) div High(Word));
  if AVirtualDesktop.Width > 1 then
    AX := (PixelX - AVirtualDesktop.Left) * High(Word) div
      (AVirtualDesktop.Width - 1)
  else
    AX := 0;
  if AVirtualDesktop.Height > 1 then
    AY := (PixelY - AVirtualDesktop.Top) * High(Word) div
      (AVirtualDesktop.Height - 1)
  else
    AY := 0;
end;

constructor TWindowsRemoteInputInjector.Create(
  const ASender: IWindowsInputSender);
begin
  inherited Create;
  InitCriticalSection(FLock);
  if not Assigned(ASender) then
  begin
    DoneCriticalSection(FLock);
    raise EArgumentNilException.Create('Windows input sender is required');
  end;
  FSender := ASender;
  FTargetRegion := CreateCaptureRegion(0, 0,
    GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN));
end;

destructor TWindowsRemoteInputInjector.Destroy;
begin
  SetEnabled(False);
  FSender := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TWindowsRemoteInputInjector.SetEnabled(AEnabled: Boolean);
begin
  EnterCriticalSection(FLock);
  try
    if FEnabled and not AEnabled then
    begin
      FEnabled := False;
      ReleaseHeldInput;
    end
    else
      FEnabled := AEnabled;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWindowsRemoteInputInjector.IsEnabled: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FEnabled;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TWindowsRemoteInputInjector.SetTargetRegion(
  const ARegion: TCaptureRegion);
begin
  ValidateCaptureRegion(ARegion);
  EnterCriticalSection(FLock);
  try
    if FEnabled then
      raise EWindowsRemoteInput.Create(
        'Cannot change the target monitor while remote input is enabled');
    FTargetRegion := ARegion;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TWindowsRemoteInputInjector.ReleaseHeldInput;
var
  Button: TRemotePointerButton;
  Command: TWindowsInputCommand;
  Index: SizeInt;
begin
  for Button := rpbLeft to rpbForward do
    if Button in FHeldButtons then
    begin
      Command := Default(TWindowsInputCommand);
      Command.Kind := wickMouse;
      case Button of
        rpbLeft: Command.Flags := WINDOWS_MOUSEEVENTF_LEFTUP;
        rpbRight: Command.Flags := WINDOWS_MOUSEEVENTF_RIGHTUP;
        rpbMiddle: Command.Flags := WINDOWS_MOUSEEVENTF_MIDDLEUP;
        rpbBack, rpbForward:
          begin
            Command.Flags := WINDOWS_MOUSEEVENTF_XUP;
            if Button = rpbBack then Command.Data := 1 else Command.Data := 2;
          end;
      end;
      FSender.SendCommand(Command);
    end;
  FHeldButtons := [];
  for Index := High(FHeldKeys) downto 0 do
  begin
    Command := Default(TWindowsInputCommand);
    Command.Kind := wickKeyboard;
    Command.ScanCode := FHeldKeys[Index].ScanCode;
    Command.Flags := WINDOWS_KEYEVENTF_SCANCODE or WINDOWS_KEYEVENTF_KEYUP;
    if FHeldKeys[Index].Extended then
      Command.Flags := Command.Flags or WINDOWS_KEYEVENTF_EXTENDEDKEY;
    FSender.SendCommand(Command);
  end;
  FHeldKeys := nil;
end;

{ One character, as the one or two UTF-16 units Windows wants.

  The downs first and the ups afterwards, rather than a down and an up for
  each: a character outside the basic plane is two surrogate halves that mean
  nothing apart, and Windows assembles them from consecutive inputs. Splitting
  the pair with an intervening key-up is how such a character arrives as two
  question marks. }
procedure TWindowsRemoteInputInjector.SendText(ACodePoint: Cardinal);
var
  Command: TWindowsInputCommand;
  Index: Integer;
  Units: array[0..1] of Word;
  UnitCount: Integer;
begin
  if ACodePoint > $FFFF then
  begin
    UnitCount := 2;
    Units[0] := Word($D800 + ((ACodePoint - $10000) shr 10));
    Units[1] := Word($DC00 + ((ACodePoint - $10000) and $3FF));
  end
  else
  begin
    UnitCount := 1;
    Units[0] := Word(ACodePoint);
  end;
  for Index := 0 to UnitCount - 1 do
  begin
    Command := Default(TWindowsInputCommand);
    Command.Kind := wickKeyboard;
    Command.ScanCode := Units[Index];
    Command.Flags := WINDOWS_KEYEVENTF_UNICODE;
    FSender.SendCommand(Command);
  end;
  for Index := 0 to UnitCount - 1 do
  begin
    Command := Default(TWindowsInputCommand);
    Command.Kind := wickKeyboard;
    Command.ScanCode := Units[Index];
    Command.Flags := WINDOWS_KEYEVENTF_UNICODE or WINDOWS_KEYEVENTF_KEYUP;
    FSender.SendCommand(Command);
  end;
end;

procedure TWindowsRemoteInputInjector.Inject(const AEvent: TRemoteInputEvent);
var
  Command: TWindowsInputCommand;
  Extended: Boolean;
  Index: SizeInt;
  ScanCode: Word;
begin
  ValidateRemoteInputEvent(AEvent);
  EnterCriticalSection(FLock);
  try
    if not FEnabled then
      { Geometry changes briefly suspend injection while session permission
        remains granted. Discard these events, as the macOS injector does. }
      Exit;
    Command := Default(TWindowsInputCommand);
    case AEvent.Kind of
    riekPointerMove:
      begin
        Command.Kind := wickMouse;
        MapNormalizedPointToVirtualDesktop(FTargetRegion,
          CreateCaptureRegion(GetSystemMetrics(SM_XVIRTUALSCREEN),
          GetSystemMetrics(SM_YVIRTUALSCREEN),
          GetSystemMetrics(SM_CXVIRTUALSCREEN),
          GetSystemMetrics(SM_CYVIRTUALSCREEN)), AEvent.NormalizedX,
          AEvent.NormalizedY, Command.X, Command.Y);
        Command.Flags := WINDOWS_MOUSEEVENTF_MOVE or
          WINDOWS_MOUSEEVENTF_ABSOLUTE or WINDOWS_MOUSEEVENTF_VIRTUALDESK;
      end;
    riekPointerButton:
      begin
        Command.Kind := wickMouse;
        case AEvent.Button of
          rpbLeft: if AEvent.Action = riaPress then
            Command.Flags := WINDOWS_MOUSEEVENTF_LEFTDOWN else
            Command.Flags := WINDOWS_MOUSEEVENTF_LEFTUP;
          rpbRight: if AEvent.Action = riaPress then
            Command.Flags := WINDOWS_MOUSEEVENTF_RIGHTDOWN else
            Command.Flags := WINDOWS_MOUSEEVENTF_RIGHTUP;
          rpbMiddle: if AEvent.Action = riaPress then
            Command.Flags := WINDOWS_MOUSEEVENTF_MIDDLEDOWN else
            Command.Flags := WINDOWS_MOUSEEVENTF_MIDDLEUP;
          rpbBack, rpbForward:
            begin
              if AEvent.Action = riaPress then
                Command.Flags := WINDOWS_MOUSEEVENTF_XDOWN
              else
                Command.Flags := WINDOWS_MOUSEEVENTF_XUP;
              if AEvent.Button = rpbBack then Command.Data := 1 else Command.Data := 2;
            end;
        end;
        if AEvent.Action = riaPress then
          Include(FHeldButtons, AEvent.Button)
        else
          Exclude(FHeldButtons, AEvent.Button);
      end;
    riekPointerWheel:
      begin
        Command.Kind := wickMouse;
        Command.Data := Cardinal(AEvent.WheelDelta);
        Command.Flags := WINDOWS_MOUSEEVENTF_WHEEL;
      end;
    riekKey:
      begin
        if not MapHidKeyboardUsage(AEvent.HidUsagePage, AEvent.HidUsageId,
          ScanCode, Extended) then
          raise EWindowsRemoteInput.CreateFmt('Unsupported HID keyboard usage %d:%d',
            [AEvent.HidUsagePage, AEvent.HidUsageId]);
        Command.Kind := wickKeyboard;
        Command.ScanCode := ScanCode;
        Command.Flags := WINDOWS_KEYEVENTF_SCANCODE;
        if Extended then
          Command.Flags := Command.Flags or WINDOWS_KEYEVENTF_EXTENDEDKEY;
        if AEvent.Action = riaRelease then
          Command.Flags := Command.Flags or WINDOWS_KEYEVENTF_KEYUP;
        if AEvent.Action = riaPress then
        begin
          for Index := 0 to High(FHeldKeys) do
            if (FHeldKeys[Index].UsagePage = AEvent.HidUsagePage) and
              (FHeldKeys[Index].UsageId = AEvent.HidUsageId) then
              Break;
          if Index > High(FHeldKeys) then
          begin
            Index := Length(FHeldKeys);
            SetLength(FHeldKeys, Index + 1);
            FHeldKeys[Index].UsagePage := AEvent.HidUsagePage;
            FHeldKeys[Index].UsageId := AEvent.HidUsageId;
            FHeldKeys[Index].ScanCode := ScanCode;
            FHeldKeys[Index].Extended := Extended;
          end;
        end
        else
          for Index := High(FHeldKeys) downto 0 do
            if (FHeldKeys[Index].UsagePage = AEvent.HidUsagePage) and
              (FHeldKeys[Index].UsageId = AEvent.HidUsageId) then
            begin
              if Index < High(FHeldKeys) then
                Move(FHeldKeys[Index + 1], FHeldKeys[Index],
                  (High(FHeldKeys) - Index) * SizeOf(THeldKey));
              SetLength(FHeldKeys, Length(FHeldKeys) - 1);
              Break;
            end;
      end;
    riekText:
      begin
        { A character, written whatever this machine's own layout says.

          KEYEVENTF_UNICODE puts the character where the scan code would go
          and leaves the virtual key empty, and Windows delivers it to the
          focused window without consulting a layout at all. That is the
          point: the person typing is on their own keyboard, and what they
          typed is what has to appear.

          Nothing is held. A character was neither pressed nor released, so
          there is no entry in the held list and nothing to let go of when
          control is revoked - which is why this returns here rather than
          falling through to the single command sent below. }
        SendText(AEvent.CodePoint);
        Exit;
      end;
    end;
    FSender.SendCommand(Command);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
