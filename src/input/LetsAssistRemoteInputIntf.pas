unit LetsAssistRemoteInputIntf;

{$mode objfpc}{$H+}
{$interfaces com}

interface

type
  TRemoteInputEventKind = (
    riekPointerMove = 1,
    riekPointerButton = 2,
    riekPointerWheel = 3,
    riekKey = 4
  );

  TRemoteInputAction = (
    riaNone = 0,
    riaPress = 1,
    riaRelease = 2
  );

  TRemotePointerButton = (
    rpbNone = 0,
    rpbLeft = 1,
    rpbRight = 2,
    rpbMiddle = 3,
    rpbBack = 4,
    rpbForward = 5
  );

  TRemoteInputEvent = record
    Kind: TRemoteInputEventKind;
    Action: TRemoteInputAction;
    Button: TRemotePointerButton;
    Sequence: QWord;
    NormalizedX: Word;
    NormalizedY: Word;
    WheelDelta: LongInt;
    HidUsagePage: Word;
    HidUsageId: Word;
  end;

  IRemoteInputEventSink = interface
    ['{E3FC657C-8D4A-4B2B-9E3E-4D6B7F9C299B}']
    procedure ConsumeRemoteInput(const AEvent: TRemoteInputEvent);
  end;

  IRemoteInputInjector = interface
    ['{12241B95-E9AF-4EC0-9A46-BE91646E2B42}']
    procedure SetEnabled(AEnabled: Boolean);
    function IsEnabled: Boolean;
    procedure Inject(const AEvent: TRemoteInputEvent);
  end;

implementation

end.
