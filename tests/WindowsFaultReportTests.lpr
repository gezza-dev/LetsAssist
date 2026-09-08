program WindowsFaultReportTests;

{$mode objfpc}{$H+}

{ The filter itself can only be exercised by a process that is ending, and it
  reports what it can rather than promising to fire - whether a given fault
  reaches it or is claimed by the runtime first is the whole open question.

  What can be checked, and is the part most likely to be wrong, is the piece
  that turns a fault address into something a person can act on: the module it
  belongs to. Our own executable, msquic.dll, a Media Foundation transform and
  a display driver are four different investigations. }

uses
  SysUtils,
  Windows,
  WindowsFaultReport;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure Run;
var
  Described: string;
  KernelAddress: Pointer;
begin
  KernelAddress := GetProcAddress(GetModuleHandle('kernel32'), 'Sleep');
  Check(Assigned(KernelAddress),
    'Could not find a known address to describe');
  Described := DescribeFaultLocation(KernelAddress);
  Check(Pos('0x', Described) = 1,
    'A fault location did not start with its address: ' + Described);
  Check(Pos('kernel32', LowerCase(Described)) > 0,
    'A fault location did not name the module it falls inside: ' + Described);
  Check(Pos('+0x', Described) > 0, 'Missing module-relative fault offset');
  Check(DescribeExceptionCode($C0000420) = 'assertion failure (0xC0000420)',
    'MsQuic assertion status was not identified');

  { An address that belongs to no module still has to describe itself, because
    that is exactly the case worth reporting: a fault on freed or unmapped
    memory. }
  Described := DescribeFaultLocation(Pointer(PtrUInt($10)));
  Check(Pos('0x', Described) = 1,
    'An address outside every module was not described: ' + Described);
  Check(Pos(' in ', Described) = 0,
    'An address outside every module was attributed to one: ' + Described);

  WriteLn('LetsAssist Windows fault location tests: OK');
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
