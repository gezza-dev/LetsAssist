unit WindowsPlatformCompatibility;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TWindowsMsQuicBackend = (
    wqbSchannel,
    wqbOpenSsl
  );

  TWindowsCompatibility = record
    MajorVersion: Cardinal;
    BuildNumber: Cardinal;
    MsQuicBackend: TWindowsMsQuicBackend;
  end;

function SelectWindowsMsQuicBackend(AMajorVersion,
  ABuildNumber: Cardinal): TWindowsMsQuicBackend;
function CurrentWindowsCompatibility: TWindowsCompatibility;
function WindowsMsQuicLibraryName(
  ABackend: TWindowsMsQuicBackend): string;
function WindowsMsQuicBackendName(
  ABackend: TWindowsMsQuicBackend): string;

implementation

uses
  Windows;

const
  MINIMUM_WINDOWS_10_BUILD = 19045;
  FIRST_WINDOWS_11_BUILD = 22000;

type
  TRtlOsVersionInfoW = record
    Size: ULONG;
    MajorVersion: ULONG;
    MinorVersion: ULONG;
    BuildNumber: ULONG;
    PlatformId: ULONG;
    ServicePack: array[0..127] of WideChar;
  end;

function RtlGetVersion(var AVersion: TRtlOsVersionInfoW): LongInt; stdcall;
  external 'ntdll.dll';

function SelectWindowsMsQuicBackend(AMajorVersion,
  ABuildNumber: Cardinal): TWindowsMsQuicBackend;
begin
  if AMajorVersion <> 10 then
    raise ENotSupportedException.CreateFmt(
      'Unsupported Windows version %d (Windows 10 22H2 or Windows 11 required)',
      [AMajorVersion]);
  if ABuildNumber < MINIMUM_WINDOWS_10_BUILD then
    raise ENotSupportedException.CreateFmt(
      'Unsupported Windows build %d (minimum Windows 10 22H2 build %d)',
      [ABuildNumber, MINIMUM_WINDOWS_10_BUILD]);
  if ABuildNumber < FIRST_WINDOWS_11_BUILD then
    Result := wqbOpenSsl
  else
    Result := wqbSchannel;
end;

function CurrentWindowsCompatibility: TWindowsCompatibility;
var
  Version: TRtlOsVersionInfoW;
begin
  Version := Default(TRtlOsVersionInfoW);
  Version.Size := SizeOf(Version);
  if RtlGetVersion(Version) <> 0 then
    raise EOSError.Create('Unable to determine the Windows version');
  Result.MajorVersion := Version.MajorVersion;
  Result.BuildNumber := Version.BuildNumber;
  Result.MsQuicBackend := SelectWindowsMsQuicBackend(
    Result.MajorVersion, Result.BuildNumber);
end;

function WindowsMsQuicLibraryName(
  ABackend: TWindowsMsQuicBackend): string;
begin
  case ABackend of
    wqbSchannel: Result := 'msquic.dll';
    wqbOpenSsl: Result := 'msquic-openssl.dll';
  end;
end;

function WindowsMsQuicBackendName(
  ABackend: TWindowsMsQuicBackend): string;
begin
  case ABackend of
    wqbSchannel: Result := 'Schannel';
    wqbOpenSsl: Result := 'OpenSSL';
  end;
end;

end.
