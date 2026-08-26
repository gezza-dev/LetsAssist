unit WindowsMediaFoundationCodecApi;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  ActiveX,
  MediaFoundationMinimal,
  Windows;

type
  ICodecAPI = interface(IUnknown)
    ['{901DB4C7-31CE-41A2-85DC-8FA0BF41B8DA}']
    function IsSupported(AProperty: PGUID): HRESULT; stdcall;
    function IsModifiable(AProperty: PGUID): HRESULT; stdcall;
    function GetParameterRange(AProperty: PGUID; AMinimum, AMaximum,
      AStep: Pointer): HRESULT; stdcall;
    function GetParameterValues(AProperty: PGUID; out AValues: Pointer;
      out AValueCount: ULONG): HRESULT; stdcall;
    function GetDefaultValue(AProperty: PGUID; AValue: Pointer): HRESULT; stdcall;
    function GetValue(AProperty: PGUID; AValue: Pointer): HRESULT; stdcall;
    function SetValue(AProperty: PGUID; AValue: Pointer): HRESULT; stdcall;
    function RegisterForEvent(AProperty: PGUID; AUserData: PtrInt): HRESULT; stdcall;
    function UnregisterForEvent(AProperty: PGUID): HRESULT; stdcall;
    function SetAllDefaults: HRESULT; stdcall;
    function SetValueWithNotify(AProperty: PGUID; AValue: Pointer;
      out AChangedProperties: Pointer; out AChangedPropertyCount: ULONG): HRESULT; stdcall;
    function SetAllDefaultsWithNotify(out AChangedProperties: Pointer;
      out AChangedPropertyCount: ULONG): HRESULT; stdcall;
    function GetAllSettings(AStream: IStream): HRESULT; stdcall;
    function SetAllSettings(AStream: IStream): HRESULT; stdcall;
    function SetAllSettingsWithNotify(AStream: IStream;
      out AChangedProperties: Pointer; out AChangedPropertyCount: ULONG): HRESULT; stdcall;
  end;

  TH264RealtimeCodecConfiguration = record
    CodecApiAvailable: Boolean;
    LowLatencySupported: Boolean;
    LowLatencyApplied: Boolean;
    RealTimeSupported: Boolean;
    RealTimeApplied: Boolean;
    BPictureCountSupported: Boolean;
    BPicturesDisabled: Boolean;
  end;

const
  CODECAPI_AVEncCommonRealTime: TGUID =
    '{143A0FF6-A131-43DA-B81E-98FBB8EC378E}';
  CODECAPI_AVEncMPVDefaultBPictureCount: TGUID =
    '{8D390AAC-DC5C-4200-B57F-814D04BABAB2}';
  CODECAPI_AVLowLatencyMode: TGUID =
    '{9C27891A-ED7A-40E1-88E8-B22727A024EE}';

function ConfigureH264EncoderForRealtime(const ATransform: IMFTransform;
  out AConfiguration: TH264RealtimeCodecConfiguration): Boolean;
function DescribeH264RealtimeCodecConfiguration(
  const AConfiguration: TH264RealtimeCodecConfiguration): string;

implementation

uses
  SysUtils,
  Variants;

procedure InitializeBooleanVariant(out AValue: OleVariant; AEnabled: Boolean);
begin
  AValue := Unassigned;
  TVarData(AValue).VType := varBoolean;
  if AEnabled then
    TVarData(AValue).VBoolean := WordBool(-1)
  else
    TVarData(AValue).VBoolean := WordBool(0);
end;

procedure InitializeCardinalVariant(out AValue: OleVariant; ACardinal: Cardinal);
begin
  AValue := Unassigned;
  TVarData(AValue).VType := varLongWord;
  TVarData(AValue).VLongWord := ACardinal;
end;

function TrySetBooleanProperty(const ACodecApi: ICodecAPI;
  const AProperty: TGUID; AEnabled: Boolean; out ASupported: Boolean): Boolean;
var
  CurrentValue: OleVariant;
  RequestedValue: OleVariant;
  Status: HRESULT;
begin
  Result := False;
  ASupported := ACodecApi.IsSupported(@AProperty) = S_OK;
  if not ASupported then
    Exit;
  InitializeBooleanVariant(RequestedValue, AEnabled);
  Status := ACodecApi.SetValue(@AProperty, @TVarData(RequestedValue));
  if Status <> S_OK then
    Exit;
  CurrentValue := Unassigned;
  Status := ACodecApi.GetValue(@AProperty, @TVarData(CurrentValue));
  Result := (Status = S_OK) and
    (TVarData(CurrentValue).VType = varBoolean) and
    (Boolean(TVarData(CurrentValue).VBoolean) = AEnabled);
end;

function TrySetCardinalProperty(const ACodecApi: ICodecAPI;
  const AProperty: TGUID; ACardinal: Cardinal; out ASupported: Boolean): Boolean;
var
  CurrentValue: OleVariant;
  RequestedValue: OleVariant;
  Status: HRESULT;
begin
  Result := False;
  ASupported := ACodecApi.IsSupported(@AProperty) = S_OK;
  if not ASupported then
    Exit;
  InitializeCardinalVariant(RequestedValue, ACardinal);
  Status := ACodecApi.SetValue(@AProperty, @TVarData(RequestedValue));
  if Status <> S_OK then
    Exit;
  CurrentValue := Unassigned;
  Status := ACodecApi.GetValue(@AProperty, @TVarData(CurrentValue));
  Result := (Status = S_OK) and
    (TVarData(CurrentValue).VType = varLongWord) and
    (TVarData(CurrentValue).VLongWord = ACardinal);
end;

function ConfigureH264EncoderForRealtime(const ATransform: IMFTransform;
  out AConfiguration: TH264RealtimeCodecConfiguration): Boolean;
var
  CodecApi: ICodecAPI;
begin
  AConfiguration := Default(TH264RealtimeCodecConfiguration);
  Result := Assigned(ATransform) and
    (ATransform.QueryInterface(ICodecAPI, CodecApi) = S_OK);
  if not Result then
    Exit;
  AConfiguration.CodecApiAvailable := True;
  AConfiguration.LowLatencyApplied := TrySetBooleanProperty(CodecApi,
    CODECAPI_AVLowLatencyMode, True, AConfiguration.LowLatencySupported);
  AConfiguration.RealTimeApplied := TrySetBooleanProperty(CodecApi,
    CODECAPI_AVEncCommonRealTime, True, AConfiguration.RealTimeSupported);
  AConfiguration.BPicturesDisabled := TrySetCardinalProperty(CodecApi,
    CODECAPI_AVEncMPVDefaultBPictureCount, 0,
    AConfiguration.BPictureCountSupported);
  Result := AConfiguration.LowLatencyApplied;
end;

function AppliedDescription(ASupported, AApplied: Boolean): string;
begin
  if not ASupported then
    Result := 'unsupported'
  else if AApplied then
    Result := 'applied'
  else
    Result := 'rejected';
end;

function DescribeH264RealtimeCodecConfiguration(
  const AConfiguration: TH264RealtimeCodecConfiguration): string;
begin
  if not AConfiguration.CodecApiAvailable then
    Exit('ICodecAPI unavailable');
  Result := Format('ICodecAPI low-latency %s, real-time %s, B-frames disabled %s',
    [AppliedDescription(AConfiguration.LowLatencySupported,
      AConfiguration.LowLatencyApplied),
    AppliedDescription(AConfiguration.RealTimeSupported,
      AConfiguration.RealTimeApplied),
    AppliedDescription(AConfiguration.BPictureCountSupported,
      AConfiguration.BPicturesDisabled)]);
end;

end.
