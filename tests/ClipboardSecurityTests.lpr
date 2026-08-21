program ClipboardSecurityTests;

{$mode objfpc}{$H+}

uses
  LetsAssistClipboardSecurity,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

begin
  Check(not SensitiveClipboardLeaseExpired(2000, 1999),
    'Password clipboard lease expired too early');
  Check(SensitiveClipboardLeaseExpired(2000, 2000),
    'Password clipboard lease did not expire at its deadline');
  Check(not SensitiveClipboardLeaseExpired(0, 2001),
    'Inactive password clipboard lease expired');
  Check(SensitiveClipboardContentIsUnchanged('a1b2c3d4', 'a1b2c3d4',
    42, 42), 'Unchanged copied password was not selected for clearing');
  Check(not SensitiveClipboardContentIsUnchanged('new clipboard text',
    'a1b2c3d4', 42, 42),
    'Newer user clipboard content was selected for clearing');
  Check(not SensitiveClipboardContentIsUnchanged('a1b2c3d4', 'a1b2c3d4',
    43, 42), 'A changed clipboard sequence was ignored');
  Check(not SensitiveClipboardContentIsUnchanged('', 'a1b2c3d4', 42, 42),
    'Empty clipboard was selected for clearing');
  Check(not SensitiveClipboardContentIsUnchanged('a1b2c3d4', '', 42, 42),
    'Empty expected secret was accepted');
  WriteLn('Sensitive clipboard expiry policy: OK');
end.
