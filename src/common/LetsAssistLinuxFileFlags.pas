unit LetsAssistLinuxFileFlags;
{$mode objfpc}{$H+}
interface
uses BaseUnix;
const
  { Linux arm64 asm/fcntl.h overrides the generic O_NOFOLLOW value.
    FPC 3.2.2 rtl/linux/ostypes.inc does not implement this override. }
  LINUX_OPEN_NOFOLLOW = {$IFDEF CPUAARCH64}$8000{$ELSE}O_NOFOLLOW{$ENDIF};
implementation
end.
