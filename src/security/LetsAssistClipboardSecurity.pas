unit LetsAssistClipboardSecurity;

{$mode objfpc}{$H+}

interface

function ShouldClearSensitiveClipboard(const AClipboardText,
  AExpectedSecret: string; ADeadlineTick, ANowTick: QWord): Boolean;

implementation

function ShouldClearSensitiveClipboard(const AClipboardText,
  AExpectedSecret: string; ADeadlineTick, ANowTick: QWord): Boolean;
begin
  Result := (ADeadlineTick > 0) and (ANowTick >= ADeadlineTick) and
    (AExpectedSecret <> '') and (AClipboardText = AExpectedSecret);
end;

end.
