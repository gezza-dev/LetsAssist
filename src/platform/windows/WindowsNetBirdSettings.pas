unit WindowsNetBirdSettings;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

{ What the technician tells LetsAssist about their own NetBird account.

  Two credentials, because they are two different things and either can do the
  job:

  A **personal access token** is permission to create setup keys. It never
  leaves this machine: the client mints a fresh key for each session -
  ephemeral, single use, short lived - and only that key travels to the
  assisted machine. It is also the heavier secret, because a token carrying an
  admin role can do everything else the NetBird API allows on that tenant.

  A **setup key** is a key that enrols a machine. Written here by hand, the
  same long-lived key travels to every assisted machine, and anyone who
  learned it could join the technician's network.

  Both are held the way the device signing key is: wrapped with DPAPI under
  the logged-on user, with entropy of their own so a blob taken from this file
  is of no use to another application running as the same user. That is
  protection at rest and nothing more - anything running as that user can
  still read them, which is why the token's role is worth choosing carefully
  and why a service user dedicated to this is better than a personal one. }

type
  ENetBirdSettings = class(Exception);

  { Which of the two the technician has chosen to use. Both may be stored;
    only the chosen one is used, and the page shows only the chosen one. }
  TNetBirdCredential = (
    ncSetupKey,
    ncPersonalAccessToken
  );

  TNetBirdSettings = record
    { Permission to mint keys. }
    PersonalAccessToken: string;
    { A key written by hand. }
    SetupKey: string;
    { The management server, empty for NetBird's own cloud. Present so that a
      self-hosted control plane needs no new build. }
    ManagementUrl: string;
    { The one that is used. Chosen explicitly, not inferred from which fields
      happen to be filled: a technician who has typed both in over time should
      not have the choice made for them by whichever one they typed last. }
    Preferred: TNetBirdCredential;
  end;

  TWindowsNetBirdSettings = class
  private
    FFileName: string;
  public
    constructor Create(const AFileName: string);
    { Reads what is stored. A file that cannot be unwrapped - copied from
      another machine, or another account's - reads as empty rather than
      raising, because the technician can simply enter the credentials again
      and a machine that refuses to start is worse. }
    function Load(out ASettings: TNetBirdSettings): Boolean;
    procedure Save(const ASettings: TNetBirdSettings);
    { True when the chosen credential is actually there. A token that is
      stored but not chosen does not count: the choice is the technician's. }
    class function IsUsable(const ASettings: TNetBirdSettings): Boolean;
    { The chosen credential's value, or empty. }
    class function ChosenCredential(const ASettings: TNetBirdSettings): string;
  end;

function NetBirdCredentialName(AValue: TNetBirdCredential): string;

{$IFDEF LETSASSIST_TEST_ACCESS}
var NetBirdLoadTestHook:function(out Settings:TNetBirdSettings):Boolean;
{$ENDIF}
implementation

uses
  LetsAssistSettingsStore,
  Base64,
  Classes,
  {$IFDEF WINDOWS}WindowsProtectedSecret{$ELSE}LetsAssistNativeNetBirdSettings{$ENDIF};

const
  SETTINGS_FILE_HEADER = 'LETSASSIST-NETBIRD-1';

{ Base64 of the bytes themselves, and never of a string made out of them.

  The wrapped blob used to be handed to TEncoding.ANSI.GetString and stored as
  whatever came back. A DPAPI blob is arbitrary bytes and is not text in any
  encoding, so that decode replaced every byte it could not read and the
  credential could never be unwrapped again: saved, confirmed, and gone by the
  next start.

  It passed its test all the same, because a console test program and an LCL
  application do not run with the same default code page - the test converted
  through the machine's ANSI page and the application through UTF-8, where the
  damage is certain. The test now runs the way the application does. }
{$IFDEF WINDOWS}
function BytesToBase64(const ABytes: TBytes): string;
var
  Raw: AnsiString;
begin
  SetLength(Raw, Length(ABytes));
  if Length(ABytes) > 0 then
    Move(ABytes[0], Raw[1], Length(ABytes));
  Result := EncodeStringBase64(Raw);
end;

function Base64ToBytes(const AValue: string): TBytes;
var
  Raw: AnsiString;
begin
  Raw := DecodeStringBase64(AValue);
  SetLength(Result, Length(Raw));
  if Length(Raw) > 0 then
    Move(Raw[1], Result[0], Length(Raw));
end;

function Wrap(const AValue: string): string;
var
  Plain: UTF8String;
  Raw: TBytes;
begin
  Result := '';
  if AValue = '' then
    Exit;
  { UTF-8 explicitly, so what is stored does not depend on the code page of
    whatever program is doing the storing. }
  Plain := UTF8Encode(AValue);
  SetLength(Raw, Length(Plain));
  if Length(Plain) > 0 then
    Move(Plain[1], Raw[0], Length(Plain));
  Result := BytesToBase64(ProtectSecret(Raw));
end;

function Unwrap(const AValue: string): string;
var
  Plain: UTF8String;
  Raw: TBytes;
begin
  Result := '';
  if AValue = '' then
    Exit;
  Raw := UnprotectSecret(Base64ToBytes(AValue));
  SetLength(Plain, Length(Raw));
  if Length(Raw) > 0 then
    Move(Raw[0], Plain[1], Length(Raw));
  Result := string(Plain);
end;

{$ENDIF}
constructor TWindowsNetBirdSettings.Create(const AFileName: string);
begin
  inherited Create;
  FFileName := AFileName;
end;

function NetBirdCredentialName(AValue: TNetBirdCredential): string;
begin
  case AValue of
    ncPersonalAccessToken:
      Result := 'token';
  else
    Result := 'setup-key';
  end;
end;

class function TWindowsNetBirdSettings.ChosenCredential(
  const ASettings: TNetBirdSettings): string;
begin
  case ASettings.Preferred of
    ncPersonalAccessToken:
      Result := Trim(ASettings.PersonalAccessToken);
  else
    Result := Trim(ASettings.SetupKey);
  end;
end;

class function TWindowsNetBirdSettings.IsUsable(
  const ASettings: TNetBirdSettings): Boolean;
begin
  Result := ChosenCredential(ASettings) <> '';
end;

{$IF defined(DARWIN) or defined(LINUX)}
function NativeSettingsLibrary:string;
begin
  {$ifdef darwin}
  Result:=ExpandFileName(ExtractFilePath(ParamStr(0))+'../Frameworks/libletsassist_settings.dylib');
  {$else}
  Result:=ExtractFilePath(ParamStr(0))+'libletsassist_settings.so';
  {$endif}
end;
function TWindowsNetBirdSettings.Load(out ASettings:TNetBirdSettings):Boolean;
var Store:TNativeNetBirdSettings;C:TNativeNetBirdConfig;
begin
 {$IFDEF LETSASSIST_TEST_ACCESS}if Assigned(NetBirdLoadTestHook) then Exit(NetBirdLoadTestHook(ASettings));{$ENDIF}
 ASettings:=Default(TNetBirdSettings);C:=Default(TNativeNetBirdConfig);
 Store:=TNativeNetBirdSettings.Create(NativeSettingsLibrary);
 try
   Result:=Store.Load(C);ASettings.ManagementUrl:=C.ManagementURL;
   if C.Kind=nckToken then begin ASettings.Preferred:=ncPersonalAccessToken;ASettings.PersonalAccessToken:=C.Secret;ASettings.SetupKey:=C.OtherSecret;end
   else begin ASettings.Preferred:=ncSetupKey;ASettings.SetupKey:=C.Secret;ASettings.PersonalAccessToken:=C.OtherSecret;end;
 finally ClearNativeSecret(C.Secret);ClearNativeSecret(C.OtherSecret);Store.Free;end;
end;
procedure TWindowsNetBirdSettings.Save(const ASettings:TNetBirdSettings);
var Store:TNativeNetBirdSettings;C,Previous:TNativeNetBirdConfig;
begin
 C:=Default(TNativeNetBirdConfig);Previous:=Default(TNativeNetBirdConfig);
 Store:=TNativeNetBirdSettings.Create(NativeSettingsLibrary);
 try
   Store.Load(Previous);C.ManagementURL:=Trim(ASettings.ManagementUrl);
   if ASettings.Preferred=ncPersonalAccessToken then begin C.Kind:=nckToken;C.Secret:=Trim(ASettings.PersonalAccessToken);C.OtherSecret:=Trim(ASettings.SetupKey);end
   else begin C.Kind:=nckSetupKey;C.Secret:=Trim(ASettings.SetupKey);C.OtherSecret:=Trim(ASettings.PersonalAccessToken);end;
   Store.Save(C);
 finally ClearNativeSecret(C.Secret);ClearNativeSecret(C.OtherSecret);ClearNativeSecret(Previous.Secret);ClearNativeSecret(Previous.OtherSecret);Store.Free;end;
end;
{$ELSE}
function TWindowsNetBirdSettings.Load(
  out ASettings: TNetBirdSettings): Boolean;
var
  Lines: TStringList;
begin
  {$IFDEF LETSASSIST_TEST_ACCESS}if Assigned(NetBirdLoadTestHook) then Exit(NetBirdLoadTestHook(ASettings));{$ENDIF}
  ASettings := Default(TNetBirdSettings);
  Result := False;
  if not SettingsExist(FFileName) then
    Exit;
  Lines := TStringList.Create;
  try
    try
      ReadSettings(FFileName, Lines);
      if (Lines.Count < 3) or (Lines[0] <> SETTINGS_FILE_HEADER) then
        Exit;
      ASettings.PersonalAccessToken := Unwrap(Lines[1]);
      ASettings.SetupKey := Unwrap(Lines[2]);
      if Lines.Count > 3 then
        ASettings.ManagementUrl := Lines[3];
      { The choice is the fifth line, and a file written before there was a
        choice to make has four. Those files were written when the setup key
        was the ordinary way in, so that is what they mean. }
      ASettings.Preferred := ncSetupKey;
      if (Lines.Count > 4) and (Trim(Lines[4]) =
        NetBirdCredentialName(ncPersonalAccessToken)) then
        ASettings.Preferred := ncPersonalAccessToken;
      Result := True;
    except
      on E: Exception do
      begin
        { Unreadable rather than fatal: a settings file carried to another
          machine cannot be unwrapped there, and the answer to that is to type
          the credentials again, not to refuse to start. }
        ASettings := Default(TNetBirdSettings);
        Result := False;
      end;
    end;
  finally
    Lines.Free;
  end;
end;

procedure TWindowsNetBirdSettings.Save(const ASettings: TNetBirdSettings);
var
  DirectoryName: string;
  Lines: TStringList;
  TemporaryFileName: string;
begin
  DirectoryName := ExtractFileDir(FFileName);
  if (DirectoryName <> '') and not ForceDirectories(DirectoryName) then
    raise ENetBirdSettings.CreateFmt(
      'Unable to create the settings directory: %s', [DirectoryName]);
  TemporaryFileName := FFileName + '.tmp';
  Lines := TStringList.Create;
  try
    Lines.Add(SETTINGS_FILE_HEADER);
    Lines.Add(Wrap(Trim(ASettings.PersonalAccessToken)));
    Lines.Add(Wrap(Trim(ASettings.SetupKey)));
    Lines.Add(Trim(ASettings.ManagementUrl));
    Lines.Add(NetBirdCredentialName(ASettings.Preferred));
    if UnifiedSettings(FFileName) then
    begin WriteSettings(FFileName, Lines); Exit; end;
    Lines.SaveToFile(TemporaryFileName);
  finally
    Lines.Free;
  end;
  { Written aside and moved into place, so an interrupted save does not leave
    half a credential behind. }
  if FileExists(FFileName) and not DeleteFile(FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ENetBirdSettings.Create('Unable to replace the stored settings');
  end;
  if not RenameFile(TemporaryFileName, FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ENetBirdSettings.Create('Unable to store the settings');
  end;
end;

{$ENDIF}
end.
