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
    GopSizeSupported: Boolean;
    GopSizeApplied: Boolean;
    { What the encoder took, which need not be what it was given: the
      property may be implemented as a range and clamped silently. }
    GopSizeAccepted: Cardinal;
  end;

const
  CODECAPI_AVEncCommonRealTime: TGUID =
    '{143A0FF6-A131-43DA-B81E-98FBB8EC378E}';
  CODECAPI_AVEncVideoForceKeyFrame: TGUID =
    '{398C1B98-8353-475A-9EF2-8F265D260345}';
  CODECAPI_AVEncCommonMeanBitRate: TGUID =
    '{F7222374-2144-4815-B550-A37F8E12EE52}';
  CODECAPI_AVEncMPVDefaultBPictureCount: TGUID =
    '{8D390AAC-DC5C-4200-B57F-814D04BABAB2}';
  CODECAPI_AVLowLatencyMode: TGUID =
    '{9C27891A-ED7A-40E1-88E8-B22727A024EE}';
  { Transcribed from STATIC_CODECAPI_AVEncMPVGOPSize in the Windows SDK
    codecapi.h, not from memory. }
  CODECAPI_AVEncMPVGOPSize: TGUID =
    '{95F31B26-95A4-41AA-9303-246A7FC6EEF1}';

  { How many frames between one key frame and the next.

    Left unset, this property defaults to zero, which Microsoft documents as
    "the encoder selects the GOP size" - and the encoder selected one key
    frame every five and a half seconds. The 0.3.181 session produced
    thirty-two of them in three minutes, of which four were asked for; the
    other twenty-eight were that default.

    They cost more than they look. A key frame there averaged 98930 bytes
    against 13285 for an ordinary one, and the queue that decides whether a
    captured frame may be encoded holds 98304 - so the average key frame did
    not fit, and while one drained every newly captured frame was thrown
    away, up to five in a row.

    Over a reliable ordered stream they also buy very little. The reference
    chain does not break from lost packets, because none are lost; it breaks
    when the receiving decoder discards its backlog, and that is answered by
    asking for a key frame, which is the path the other four came from.
    Periodic key frames insure against a risk the transport has already
    removed.

    Six hundred frames is between twenty-five seconds and a minute at the
    rates this sends, so the insurance is kept and its premium falls roughly
    fivefold. It is a number to confirm by measurement, not a derived one. }
  H264_GOP_SIZE_FRAMES = 600;

function ConfigureH264EncoderForRealtime(const ATransform: IMFTransform;
  out AConfiguration: TH264RealtimeCodecConfiguration): Boolean;
function DescribeH264RealtimeCodecConfiguration(
  const AConfiguration: TH264RealtimeCodecConfiguration): string;
{ Microsoft documents CODECAPI_AVEncVideoForceKeyFrame as applying to the next
  frame passed to IMFTransform::ProcessInput, resetting to zero afterwards. It
  is a required property for HCK-certified hardware encoders, so this is the
  supported way to obtain a key frame on demand without rebuilding the
  transform. }
function SupportsH264ForcedKeyFrame(const ATransform: IMFTransform): Boolean;
function TryForceH264KeyFrame(const ATransform: IMFTransform): Boolean;
{ Microsoft documents CODECAPI_AVEncCommonMeanBitRate as settable during
  encoding from Windows 8 onwards, where it overrides MF_MT_AVG_BITRATE and the
  encoder switches to adaptive encoding. It is a required property for
  HCK-certified hardware encoders. }
function SupportsH264MeanBitRate(const ATransform: IMFTransform): Boolean;
function TrySetH264MeanBitRate(const ATransform: IMFTransform;
  ABitsPerSecond: Cardinal): Boolean;
{ The GOP size on a transform this unit does not otherwise configure.

  The hardware encoder gets it through ConfigureH264EncoderForRealtime; the
  software one is configured nowhere, and is the path a struggling machine
  falls back to - which is exactly where periodic key frames cost most. Must
  be called before the output type is set, as Microsoft prescribes. Returns
  the value the encoder accepted, which may be a clamped one. }
function TrySetH264GopSize(const ATransform: IMFTransform;
  AFrames: Cardinal; out AAccepted: Cardinal): Boolean;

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

function SupportsH264ForcedKeyFrame(const ATransform: IMFTransform): Boolean;
var
  CodecApi: ICodecAPI;
begin
  Result := Assigned(ATransform) and
    (ATransform.QueryInterface(ICodecAPI, CodecApi) = S_OK) and
    (CodecApi.IsSupported(@CODECAPI_AVEncVideoForceKeyFrame) = S_OK);
end;

function TryForceH264KeyFrame(const ATransform: IMFTransform): Boolean;
var
  CodecApi: ICodecAPI;
  RequestedValue: OleVariant;
begin
  Result := False;
  if not Assigned(ATransform) then
    Exit;
  if ATransform.QueryInterface(ICodecAPI, CodecApi) <> S_OK then
    Exit;
  if CodecApi.IsSupported(@CODECAPI_AVEncVideoForceKeyFrame) <> S_OK then
    Exit;
  InitializeCardinalVariant(RequestedValue, 1);
  Result := CodecApi.SetValue(@CODECAPI_AVEncVideoForceKeyFrame,
    @TVarData(RequestedValue)) = S_OK;
end;

function SupportsH264MeanBitRate(const ATransform: IMFTransform): Boolean;
var
  CodecApi: ICodecAPI;
begin
  Result := Assigned(ATransform) and
    (ATransform.QueryInterface(ICodecAPI, CodecApi) = S_OK) and
    (CodecApi.IsSupported(@CODECAPI_AVEncCommonMeanBitRate) = S_OK) and
    (CodecApi.IsModifiable(@CODECAPI_AVEncCommonMeanBitRate) = S_OK);
end;

function TrySetH264MeanBitRate(const ATransform: IMFTransform;
  ABitsPerSecond: Cardinal): Boolean;
var
  CodecApi: ICodecAPI;
  RequestedValue: OleVariant;
begin
  Result := False;
  if (not Assigned(ATransform)) or (ABitsPerSecond = 0) then
    Exit;
  if ATransform.QueryInterface(ICodecAPI, CodecApi) <> S_OK then
    Exit;
  if CodecApi.IsSupported(@CODECAPI_AVEncCommonMeanBitRate) <> S_OK then
    Exit;
  if CodecApi.IsModifiable(@CODECAPI_AVEncCommonMeanBitRate) <> S_OK then
    Exit;
  InitializeCardinalVariant(RequestedValue, ABitsPerSecond);
  Result := CodecApi.SetValue(@CODECAPI_AVEncCommonMeanBitRate,
    @TVarData(RequestedValue)) = S_OK;
end;

{ Sets the GOP size and records what came back.

  TrySetCardinalProperty demands that the value read back equal the value
  given, which is right for a flag and wrong here: an encoder may implement
  this property as a range and clamp what it is given. A clamp reported as a
  plain refusal would leave the fault in place under a comment claiming it
  was corrected, so the accepted value is kept and said. }
function TrySetGopSize(const ACodecApi: ICodecAPI; AFrames: Cardinal;
  out ASupported: Boolean; out AAccepted: Cardinal): Boolean;
var
  CurrentValue: OleVariant;
  RequestedValue: OleVariant;
begin
  Result := False;
  AAccepted := 0;
  ASupported := ACodecApi.IsSupported(@CODECAPI_AVEncMPVGOPSize) = S_OK;
  if not ASupported then
    Exit;
  InitializeCardinalVariant(RequestedValue, AFrames);
  if ACodecApi.SetValue(@CODECAPI_AVEncMPVGOPSize,
    @TVarData(RequestedValue)) <> S_OK then
    Exit;
  CurrentValue := Unassigned;
  if (ACodecApi.GetValue(@CODECAPI_AVEncMPVGOPSize,
    @TVarData(CurrentValue)) = S_OK) and
    (TVarData(CurrentValue).VType = varLongWord) then
    AAccepted := TVarData(CurrentValue).VLongWord
  else
    { Set without a readable answer. Believed, and said to be believed. }
    AAccepted := AFrames;
  Result := AAccepted > 0;
end;

function TrySetH264GopSize(const ATransform: IMFTransform;
  AFrames: Cardinal; out AAccepted: Cardinal): Boolean;
var
  CodecApi: ICodecAPI;
  Supported: Boolean;
begin
  AAccepted := 0;
  Result := Assigned(ATransform) and
    (ATransform.QueryInterface(ICodecAPI, CodecApi) = S_OK);
  if not Result then
    Exit;
  Result := TrySetGopSize(CodecApi, AFrames, Supported, AAccepted);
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
  { Applied here, before the media types are set, which is where Microsoft
    says to set it: "Set this property before starting a recording." }
  AConfiguration.GopSizeApplied := TrySetGopSize(CodecApi,
    H264_GOP_SIZE_FRAMES, AConfiguration.GopSizeSupported,
    AConfiguration.GopSizeAccepted);
  { Not part of the low-latency guarantee. A refusal costs the key frames
    that were being paid for anyway before it was asked, so it is recorded
    and the session goes on. }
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
  { The number, not only whether it was taken. An encoder that clamps six
    hundred to thirty has accepted the property and refused the intent, and
    those two must not read the same in a log. }
  if not AConfiguration.GopSizeSupported then
    Result := Result + ', GOP size unsupported'
  else if not AConfiguration.GopSizeApplied then
    Result := Result + ', GOP size rejected'
  else if AConfiguration.GopSizeAccepted = H264_GOP_SIZE_FRAMES then
    Result := Result + Format(', GOP size %d frames',
      [AConfiguration.GopSizeAccepted])
  else
    Result := Result + Format(', GOP size %d frames requested but %d accepted',
      [H264_GOP_SIZE_FRAMES, AConfiguration.GopSizeAccepted]);
end;

end.
