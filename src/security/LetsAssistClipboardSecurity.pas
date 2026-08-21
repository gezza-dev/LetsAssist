unit LetsAssistClipboardSecurity;

{$mode objfpc}{$H+}

interface

function SensitiveClipboardLeaseExpired(ADeadlineTick,
  ANowTick: QWord): Boolean;
function SensitiveClipboardContentIsUnchanged(const AClipboardText,
  AExpectedSecret: UnicodeString; AClipboardSequence,
  AExpectedSequence: Cardinal): Boolean;

implementation

function SensitiveClipboardLeaseExpired(ADeadlineTick,
  ANowTick: QWord): Boolean;
begin
  Result := (ADeadlineTick > 0) and (ANowTick >= ADeadlineTick);
end;

function SensitiveClipboardContentIsUnchanged(const AClipboardText,
  AExpectedSecret: UnicodeString; AClipboardSequence,
  AExpectedSequence: Cardinal): Boolean;
begin
  Result := (AExpectedSecret <> '') and
    (AClipboardSequence = AExpectedSequence) and
    (AClipboardText = AExpectedSecret);
end;

end.
