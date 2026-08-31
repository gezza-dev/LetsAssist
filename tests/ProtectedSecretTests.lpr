program ProtectedSecretTests;

{$mode objfpc}{$H+}

{ The device signing key at rest.

  It is what proves this machine holds its nine-digit identity, so anyone able
  to read it could become this machine to the rendezvous. It used to sit in
  the identity file in the clear. }

uses
  SysUtils,
  WindowsProtectedSecret;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function Same(const ALeft, ARight: TBytes): Boolean;
var
  Index: SizeInt;
begin
  Result := Length(ALeft) = Length(ARight);
  if not Result then
    Exit;
  for Index := 0 to High(ALeft) do
    if ALeft[Index] <> ARight[Index] then
      Exit(False);
end;

procedure Run;
var
  Index: Integer;
  Other: TBytes;
  Recovered: TBytes;
  Secret: TBytes;
  Wrapped: TBytes;
  WrappedAgain: TBytes;
  Refused: Boolean;
begin
  SetLength(Secret, 32);
  for Index := 0 to High(Secret) do
    Secret[Index] := Byte(Index * 7 + 3);

  Wrapped := ProtectSecret(Secret);
  Check(not Same(Wrapped, Secret), 'The secret was stored unchanged');
  Check(Length(Wrapped) > Length(Secret),
    'The protected form was no larger than the secret');

  Recovered := UnprotectSecret(Wrapped);
  Check(Same(Recovered, Secret),
    'The secret did not survive being protected and read back');

  { Marked, so an identity written by an older build - which holds the key in
    the clear - is recognised as such rather than failing as corruption. }
  Check(IsProtectedSecret(Wrapped), 'A protected secret was not recognised');
  Check(not IsProtectedSecret(Secret),
    'A key in the clear was mistaken for a protected one');
  Check(not IsProtectedSecret(nil), 'Nothing at all was called protected');

  { DPAPI adds its own randomness, so two wraps of one secret differ. A
    stored blob therefore says nothing about whether two machines hold the
    same key. }
  WrappedAgain := ProtectSecret(Secret);
  Check(not Same(Wrapped, WrappedAgain),
    'Protecting the same secret twice produced the same bytes');
  Check(Same(UnprotectSecret(WrappedAgain), Secret),
    'The second protected form did not read back');

  { A blob that has been altered must be refused rather than yielding
    something that is not the key. }
  Other := Copy(Wrapped);
  Other[High(Other)] := Other[High(Other)] xor 1;
  Refused := False;
  try
    UnprotectSecret(Other);
  except
    on E: Exception do
      Refused := True;
  end;
  Check(Refused, 'A tampered blob was unwrapped anyway');

  Refused := False;
  try
    UnprotectSecret(Secret);
  except
    on E: EWindowsProtectedSecret do
      Refused := True;
  end;
  Check(Refused, 'Something that was never protected was unwrapped');

  WriteLn('LetsAssist protected device secret tests: OK');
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
