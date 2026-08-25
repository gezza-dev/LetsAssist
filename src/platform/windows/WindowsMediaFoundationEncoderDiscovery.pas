unit WindowsMediaFoundationEncoderDiscovery;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  Windows;

function TryDiscoverHardwareH264Encoders(out ACount: DWORD;
  out AError: string): Boolean;
function TryProbeHardwareH264Encoders(out AEnumeratedCount,
  AActivatedCount, AAsyncCount, AEventDrivenCount: DWORD;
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

function TryProbeHardwareH264Encoders(out AEnumeratedCount,
  AActivatedCount, AAsyncCount, AEventDrivenCount: DWORD;
  out AError: string): Boolean;
var
  Activate: IMFActivate;
  ActivateArray: Pointer;
  ActivatePointer: Pointer;
  AsyncValue: DWORD;
  Attributes: IMFAttributes;
  ComInitialized: Boolean;
  ComStatus: HRESULT;
  EncoderIndex: DWORD;
  EnumStatus: HRESULT;
  EventGenerator: IMFMediaEventGenerator;
  MediaEvent: IMFMediaEvent;
  MediaFoundationStarted: Boolean;
  OutputType: TMftRegisterTypeInfo;
  Status: HRESULT;
  Transform: IMFTransform;
  TransformPointer: Pointer;
begin
  Result := False;
  AEnumeratedCount := 0;
  AActivatedCount := 0;
  AAsyncCount := 0;
  AEventDrivenCount := 0;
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
    Status := MFStartup(MF_VERSION, MFSTARTUP_FULL);
    if Status < 0 then
    begin
      AError := Format('Media Foundation startup failed: 0x%.8x',
        [Cardinal(Status)]);
      Exit;
    end;
    MediaFoundationStarted := True;
    OutputType.MajorType := MFMediaType_Video;
    OutputType.Subtype := MFVideoFormat_H264;
    EnumStatus := MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER,
      MFT_ENUM_FLAG_HARDWARE or MFT_ENUM_FLAG_SORTANDFILTER,
      nil, @OutputType, ActivateArray, AEnumeratedCount);
    if EnumStatus < 0 then
    begin
      AError := Format('Hardware H.264 encoder enumeration failed: 0x%.8x',
        [Cardinal(EnumStatus)]);
      Exit;
    end;
    if AEnumeratedCount > 0 then
      for EncoderIndex := 0 to AEnumeratedCount - 1 do
      begin
        ActivatePointer := PPointer(PtrUInt(ActivateArray) +
          (PtrUInt(EncoderIndex) * SizeOf(Pointer)))^;
        if ActivatePointer = nil then
        begin
          AError := Format('Hardware H.264 activation object %d is nil',
            [EncoderIndex]);
          Exit;
        end;
        Pointer(Activate) := ActivatePointer;
        Activate._AddRef;
        TransformPointer := nil;
        Attributes := nil;
        EventGenerator := nil;
        MediaEvent := nil;
        Transform := nil;
        try
          Status := Activate.ActivateObject(IMFTransform, TransformPointer);
          if Status < 0 then
          begin
            AError := Format(
              'Hardware H.264 encoder %d activation failed: 0x%.8x',
              [EncoderIndex, Cardinal(Status)]);
            Exit;
          end;
          Pointer(Transform) := TransformPointer;
          Inc(AActivatedCount);
          Status := Transform.GetAttributes(Attributes);
          if Status < 0 then
          begin
            AError := Format(
              'Hardware H.264 encoder %d attributes failed: 0x%.8x',
              [EncoderIndex, Cardinal(Status)]);
            Exit;
          end;
          AsyncValue := 0;
          if (Attributes.GetUINT32(MF_TRANSFORM_ASYNC, AsyncValue) >= 0) and
            (AsyncValue <> 0) then
          begin
            Inc(AAsyncCount);
            Status := Attributes.SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK, 1);
            if Status < 0 then
            begin
              AError := Format(
                'Hardware H.264 encoder %d async unlock failed: 0x%.8x',
                [EncoderIndex, Cardinal(Status)]);
              Exit;
            end;
            Status := Transform.QueryInterface(IMFMediaEventGenerator,
              EventGenerator);
            if Status < 0 then
            begin
              AError := Format(
                'Hardware H.264 encoder %d event interface failed: 0x%.8x',
                [EncoderIndex, Cardinal(Status)]);
              Exit;
            end;
            Status := EventGenerator.GetEvent(MF_EVENT_FLAG_NO_WAIT,
              MediaEvent);
            if (Status < 0) and not IsMediaFoundationResult(Status,
              MF_E_NO_EVENTS_AVAILABLE_VALUE) then
            begin
              AError := Format(
                'Hardware H.264 encoder %d nonblocking event probe failed: 0x%.8x',
                [EncoderIndex, Cardinal(Status)]);
              Exit;
            end;
            MediaEvent := nil;
            Inc(AEventDrivenCount);
          end;
        finally
          MediaEvent := nil;
          EventGenerator := nil;
          Attributes := nil;
          Transform := nil;
          Activate.ShutdownObject;
          Activate := nil;
        end;
      end;
    Result := True;
  finally
    ReleaseActivateArray(ActivateArray, AEnumeratedCount);
    if MediaFoundationStarted then
      MFShutdown;
    if ComInitialized then
      CoUninitialize;
  end;
end;

end.
