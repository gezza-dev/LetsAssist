unit WindowsProtectedSecret;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

{ Keeping a secret at rest, on Windows.

  The device's signing key was written to the identity file in the clear. It
  is what proves this machine holds its nine-digit identity, so anyone able to
  read that file could become this machine to the rendezvous.

  It is now wrapped with DPAPI, which encrypts under the logged-on user's own
  key material: another account on the same machine cannot unwrap it, and a
  copy of the file taken elsewhere is useless. An extra entropy value is mixed
  in so that a blob is only unwrappable by this application, and not by any
  other program running as the same user that happens to be handed the file.

  What this is not: the key remains extractable by anything running as that
  user, because DPAPI protects data rather than holding a key that cannot be
  exported. A non-exportable key would mean CNG, and CNG has no dependable
  Ed25519 across the Windows versions this has to run on - changing the
  signature algorithm to get one would mean the rendezvous could no longer
  verify it. Protection at rest is what is bought here, and it is worth
  saying which threat that leaves standing. }

type
  EWindowsProtectedSecret = class(Exception);

{ Wraps ASecret so only this user, through this application, can unwrap it. }
function ProtectSecret(const ASecret: TBytes): TBytes;
function UnprotectSecret(const AProtected: TBytes): TBytes;

{ True when the value looks like something this unit produced, so an identity
  written by an older build - which holds the key in the clear - is recognised
  rather than mistaken for a corrupt blob. }
function IsProtectedSecret(const AValue: TBytes): Boolean;

implementation

uses
  Windows;

const
  CRYPTPROTECT_UI_FORBIDDEN = $1;

  { A version byte in front, so a stored value says what it is. Without it, an
    identity file from an older build would be handed to DPAPI as though it
    were a blob and fail as corruption rather than as what it is. }
  PROTECTED_MARKER: array[0..3] of Byte = (Ord('L'), Ord('A'), Ord('P'), 1);

  { Mixed into every wrap, so a blob is bound to this use and not merely to
    the user. }
  SECRET_ENTROPY = 'letsassist-device-signing-key-v1';

type
  TDataBlob = record
    Length: DWORD;
    Data: PByte;
  end;
  PDataBlob = ^TDataBlob;

function CryptProtectData(ADataIn: PDataBlob; ADescription: PWideChar;
  AEntropy: PDataBlob; AReserved: Pointer; APrompt: Pointer; AFlags: DWORD;
  ADataOut: PDataBlob): BOOL; stdcall;
  external 'crypt32.dll' name 'CryptProtectData';
function CryptUnprotectData(ADataIn: PDataBlob; ADescription: PPWideChar;
  AEntropy: PDataBlob; AReserved: Pointer; APrompt: Pointer; AFlags: DWORD;
  ADataOut: PDataBlob): BOOL; stdcall;
  external 'crypt32.dll' name 'CryptUnprotectData';

function EntropyBlob(var AStorage: TBytes; out ABlob: TDataBlob): PDataBlob;
begin
  AStorage := TEncoding.UTF8.GetBytes(SECRET_ENTROPY);
  ABlob.Length := Length(AStorage);
  ABlob.Data := @AStorage[0];
  Result := @ABlob;
end;

function TakeBlob(var ABlob: TDataBlob): TBytes;
begin
  SetLength(Result, ABlob.Length);
  if ABlob.Length > 0 then
    Move(ABlob.Data^, Result[0], ABlob.Length);
  if ABlob.Data <> nil then
  begin
    { Zeroed before release: the plaintext of a signing key has been in it. }
    FillChar(ABlob.Data^, ABlob.Length, 0);
    LocalFree(HLOCAL(ABlob.Data));
    ABlob.Data := nil;
  end;
  ABlob.Length := 0;
end;

function IsProtectedSecret(const AValue: TBytes): Boolean;
var
  Index: Integer;
begin
  Result := Length(AValue) > Length(PROTECTED_MARKER);
  if not Result then
    Exit;
  for Index := 0 to High(PROTECTED_MARKER) do
    if AValue[Index] <> PROTECTED_MARKER[Index] then
      Exit(False);
end;

function ProtectSecret(const ASecret: TBytes): TBytes;
var
  Entropy: TDataBlob;
  EntropyStorage: TBytes;
  Input: TDataBlob;
  Output: TDataBlob;
  Wrapped: TBytes;
begin
  if Length(ASecret) = 0 then
    raise EWindowsProtectedSecret.Create('There is no secret to protect');
  Input.Length := Length(ASecret);
  Input.Data := @ASecret[0];
  Output := Default(TDataBlob);
  if not CryptProtectData(@Input, 'LetsAssist device signing key',
    EntropyBlob(EntropyStorage, Entropy), nil, nil,
    CRYPTPROTECT_UI_FORBIDDEN, @Output) then
    raise EWindowsProtectedSecret.CreateFmt(
      'The device signing key could not be protected: %d %s',
      [GetLastError, SysErrorMessage(GetLastError)]);
  Wrapped := TakeBlob(Output);
  SetLength(Result, Length(PROTECTED_MARKER) + Length(Wrapped));
  Move(PROTECTED_MARKER[0], Result[0], Length(PROTECTED_MARKER));
  if Length(Wrapped) > 0 then
    Move(Wrapped[0], Result[Length(PROTECTED_MARKER)], Length(Wrapped));
end;

function UnprotectSecret(const AProtected: TBytes): TBytes;
var
  Entropy: TDataBlob;
  EntropyStorage: TBytes;
  Input: TDataBlob;
  Output: TDataBlob;
  Payload: TBytes;
begin
  if not IsProtectedSecret(AProtected) then
    raise EWindowsProtectedSecret.Create(
      'The stored value is not a protected secret');
  Payload := Copy(AProtected, Length(PROTECTED_MARKER),
    Length(AProtected) - Length(PROTECTED_MARKER));
  Input.Length := Length(Payload);
  Input.Data := @Payload[0];
  Output := Default(TDataBlob);
  if not CryptUnprotectData(@Input, nil,
    EntropyBlob(EntropyStorage, Entropy), nil, nil,
    CRYPTPROTECT_UI_FORBIDDEN, @Output) then
    raise EWindowsProtectedSecret.CreateFmt(
      'The device signing key could not be read: %d %s',
      [GetLastError, SysErrorMessage(GetLastError)]);
  Result := TakeBlob(Output);
end;

end.
