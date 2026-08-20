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
  Check(not ShouldClearSensitiveClipboard('a1b2c3d4', 'a1b2c3d4',
    2000, 1999), 'Password clipboard lease expired too early');
  Check(ShouldClearSensitiveClipboard('a1b2c3d4', 'a1b2c3d4',
    2000, 2000), 'Unchanged copied password was not selected for clearing');
  Check(not ShouldClearSensitiveClipboard('new clipboard text', 'a1b2c3d4',
    2000, 2001), 'Newer user clipboard content was selected for clearing');
  Check(not ShouldClearSensitiveClipboard('', 'a1b2c3d4', 2000, 2001),
    'Empty clipboard was selected for clearing');
  Check(not ShouldClearSensitiveClipboard('a1b2c3d4', '', 2000, 2001),
    'Empty expected secret was accepted');
  Check(not ShouldClearSensitiveClipboard('a1b2c3d4', 'a1b2c3d4', 0, 2001),
    'Inactive password clipboard lease was selected for clearing');
  WriteLn('Sensitive clipboard expiry policy: OK');
end.
