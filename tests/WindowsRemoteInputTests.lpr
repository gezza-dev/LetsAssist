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

begin
  try
    Run;
    WriteLn('LetsAssist Windows remote input mapping tests: OK (no input injected)');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
