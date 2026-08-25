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

function MapWindowsVirtualKeyToHid(AKey: Word; out AUsageId: Word): Boolean;
const
  WVK_BACK = $08;
  WVK_TAB = $09;
  WVK_RETURN = $0D;
  WVK_SHIFT = $10;
  WVK_CONTROL = $11;
  WVK_MENU = $12;
  WVK_CAPITAL = $14;
  WVK_ESCAPE = $1B;
  WVK_SPACE = $20;
  WVK_PRIOR = $21;
  WVK_NEXT = $22;
  WVK_END = $23;
  WVK_HOME = $24;
  WVK_LEFT = $25;
  WVK_UP = $26;
  WVK_RIGHT = $27;
  WVK_DOWN = $28;
  WVK_INSERT = $2D;
  WVK_DELETE = $2E;
  WVK_LWIN = $5B;
  WVK_F1 = $70;
  WVK_F10 = $79;
  WVK_F11 = $7A;
  WVK_F12 = $7B;
begin
  AUsageId := 0;
  if (AKey >= Ord('A')) and (AKey <= Ord('Z')) then
    AUsageId := 4 + AKey - Ord('A')
  else if (AKey >= Ord('1')) and (AKey <= Ord('9')) then
    AUsageId := 30 + AKey - Ord('1')
  else if AKey = Ord('0') then
    AUsageId := 39
  else
    case AKey of
      WVK_RETURN: AUsageId := 40;
      WVK_ESCAPE: AUsageId := 41;
      WVK_BACK: AUsageId := 42;
      WVK_TAB: AUsageId := 43;
      WVK_SPACE: AUsageId := 44;
      WVK_CAPITAL: AUsageId := 57;
      WVK_F1..WVK_F10: AUsageId := 58 + AKey - WVK_F1;
      WVK_F11: AUsageId := 68;
      WVK_F12: AUsageId := 69;
      WVK_INSERT: AUsageId := 73;
      WVK_HOME: AUsageId := 74;
      WVK_PRIOR: AUsageId := 75;
      WVK_DELETE: AUsageId := 76;
      WVK_END: AUsageId := 77;
      WVK_NEXT: AUsageId := 78;
      WVK_RIGHT: AUsageId := 79;
      WVK_LEFT: AUsageId := 80;
      WVK_DOWN: AUsageId := 81;
      WVK_UP: AUsageId := 82;
      WVK_CONTROL: AUsageId := 224;
      WVK_SHIFT: AUsageId := 225;
      WVK_MENU: AUsageId := 226;
      WVK_LWIN: AUsageId := 227;
    else
      Exit(False);
    end;
  Result := True;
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
      raise EWindowsRemoteInput.Create('Windows remote input is disabled');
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
    end;
    FSender.SendCommand(Command);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
