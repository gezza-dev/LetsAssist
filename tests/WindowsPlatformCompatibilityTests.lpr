program WindowsPlatformCompatibilityTests;

{$mode objfpc}{$H+}

uses
  SysUtils,
  WindowsPlatformCompatibility;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure CheckUnsupportedBuild;
begin
  try
    SelectWindowsMsQuicBackend(10, 19044);
    raise Exception.Create('Windows 10 build 19044 was unexpectedly accepted');
  except
    on E: ENotSupportedException do
      Exit;
  end;
end;

var
  Current: TWindowsCompatibility;
begin
  try
    CheckUnsupportedBuild;
    Check(SelectWindowsMsQuicBackend(10, 19045) = wqbOpenSsl,
      'Windows 10 22H2 must select MsQuic/OpenSSL');
    Check(SelectWindowsMsQuicBackend(10, 22000) = wqbSchannel,
      'Windows 11 must select MsQuic/Schannel');
    Check(WindowsMsQuicLibraryName(wqbOpenSsl) = 'msquic-openssl.dll',
      'OpenSSL library name mismatch');
    Current := CurrentWindowsCompatibility;
    WriteLn(Format('Current Windows build %d selects MsQuic/%s',
      [Current.BuildNumber,
      WindowsMsQuicBackendName(Current.MsQuicBackend)]));
    WriteLn('Windows platform compatibility tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
