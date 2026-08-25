unit WindowsMediaFoundationEncoderDiscovery;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  Windows;

function TryDiscoverHardwareH264Encoders(out ACount: DWORD;
  out AError: string): Boolean;

implementation

uses
  ActiveX,
  MediaFoundationMinimal,
  SysUtils;

procedure ReleaseActivateArray(AArray: Pointer; ACount: DWORD);
var
  ActivatePointer: Pointer;
  Index: DWORD;
begin
  if (AArray = nil) or (ACount = 0) then
  begin
    if AArray <> nil then
      CoTaskMemFree(AArray);
    Exit;
  end;
  for Index := 0 to ACount - 1 do
  begin
    ActivatePointer := PPointer(PtrUInt(AArray) +
      (PtrUInt(Index) * SizeOf(Pointer)))^;
    if ActivatePointer <> nil then
      IUnknown(ActivatePointer)._Release;
  end;
  CoTaskMemFree(AArray);
end;

function TryDiscoverHardwareH264Encoders(out ACount: DWORD;
  out AError: string): Boolean;
var
  ActivateArray: Pointer;
  ComInitialized: Boolean;
  ComStatus: HRESULT;
  EnumStatus: HRESULT;
  MediaFoundationStarted: Boolean;
  OutputType: TMftRegisterTypeInfo;
begin
  Result := False;
  ACount := 0;
  AError := '';
  ActivateArray := nil;
  ComInitialized := False;
  MediaFoundationStarted := False;
  ComStatus := CoInitializeEx(nil, COINIT_MULTITHREADED);
  if ComStatus >= 0 then
    ComInitialized := True
  else if Cardinal(ComStatus) <> Cardinal(RPC_E_CHANGED_MODE) then
  begin
    AError := Format('COM initialization failed: 0x%.8x',
      [Cardinal(ComStatus)]);
    Exit;
  end;
  try
    EnumStatus := MFStartup(MF_VERSION, MFSTARTUP_FULL);
    if EnumStatus < 0 then
    begin
      AError := Format('Media Foundation startup failed: 0x%.8x',
        [Cardinal(EnumStatus)]);
      Exit;
    end;
    MediaFoundationStarted := True;
    OutputType.MajorType := MFMediaType_Video;
    OutputType.Subtype := MFVideoFormat_H264;
    EnumStatus := MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER,
      MFT_ENUM_FLAG_HARDWARE or MFT_ENUM_FLAG_SORTANDFILTER,
      nil, @OutputType, ActivateArray, ACount);
    if EnumStatus < 0 then
    begin
      AError := Format('Hardware H.264 encoder enumeration failed: 0x%.8x',
        [Cardinal(EnumStatus)]);
      Exit;
    end;
    Result := True;
  finally
    ReleaseActivateArray(ActivateArray, ACount);
    if MediaFoundationStarted then
      MFShutdown;
    if ComInitialized then
      CoUninitialize;
  end;
end;

end.
