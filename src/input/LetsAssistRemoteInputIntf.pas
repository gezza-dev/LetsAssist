unit LetsAssistRemoteInputIntf;

{$mode objfpc}{$H+}
{$interfaces com}

interface

type
  TRemoteInputEventKind = (
    riekPointerMove = 1,
    riekPointerButton = 2,
    riekPointerWheel = 3,
    riekKey = 4,
    { A character, rather than a key.

      A key says which position was pressed and lets the assisted machine's
      layout decide what that produces - which is right for Ctrl+Z and wrong
      for `ò`. With two machines on different layouts the person typing got
      somebody else's alphabet: the technician's Italian keyboard pressed the
      key beside L and an American assisted machine wrote `;`.

      This carries what was typed instead of where it was typed, and the
      assisted machine writes that character whatever its own layout says.
      Atomic by nature: a character has no press and no release, so Action is
      empty and there is nothing to hold or to let go of. }
    riekText = 5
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
    { The character, for riekText. A Unicode code point, not a UTF-16 unit:
      what is outside the basic plane is split into a surrogate pair by the
      half that injects it, which is the only half that has to care. }
    CodePoint: Cardinal;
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
