program MediaFoundationBindingTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  ActiveX,
  MediaFoundationMinimal,
  SysUtils,
  WindowsMediaFoundationCodecApi,
  WindowsMediaFoundationEncoderDiscovery,
  Windows;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure CheckHResult(AResult: HRESULT; const AOperation: string);
begin
  if AResult < 0 then
    raise Exception.CreateFmt('%s failed: 0x%.8x',
      [AOperation, Cardinal(AResult)]);
end;

procedure Run;
var
  ComStatus: HRESULT;
  DiscoveryError: string;
  HardwareEncoderCount: DWORD;
  HardwareEncoderActivatedCount: DWORD;
  HardwareEncoderAsyncCount: DWORD;
  HardwareEncoderEventDrivenCount: DWORD;
  HardwareEncoderStreamingCount: DWORD;
  HardwareEncoderOutputCount: DWORD;
  HardwareEncoderDrainCount: DWORD;
  Attributes: IMFAttributes;
  CodecConfiguration: TH264RealtimeCodecConfiguration;
  HardwareActivate: IMFActivate;
  InputStreams: DWORD;
  LowLatency: DWORD;
  MediaFoundationStarted: Boolean;
  OutputStreams: DWORD;
  Transform: IMFTransform;
begin
  Check(SizeOf(TMftRegisterTypeInfo) = 32,
    'Pascal MFT_REGISTER_TYPE_INFO size mismatch');
  Check(SizeOf(TMftInputStreamInfo) = 24,
    'Pascal MFT_INPUT_STREAM_INFO size mismatch');
  Check(SizeOf(TMftOutputStreamInfo) = 12,
    'Pascal MFT_OUTPUT_STREAM_INFO size mismatch');
  Check(SizeOf(TMftOutputDataBuffer) = 32,
    'Pascal MFT_OUTPUT_DATA_BUFFER size mismatch');
  Check(PackRatio(1920, 1080) = $0000078000000438,
    'Media Foundation packed ratio is invalid');

  Check(TryDiscoverHardwareH264Encoders(HardwareEncoderCount,
    DiscoveryError), DiscoveryError);
  WriteLn('Hardware H.264 encoders detected: ', HardwareEncoderCount);
  Check(TryProbeHardwareH264Encoders(HardwareEncoderCount,
    HardwareEncoderActivatedCount, HardwareEncoderAsyncCount,
    HardwareEncoderEventDrivenCount,
    DiscoveryError), DiscoveryError);
  Check(HardwareEncoderActivatedCount = HardwareEncoderCount,
    'Not every enumerated hardware H.264 encoder could be activated');
  Check(HardwareEncoderAsyncCount = HardwareEncoderCount,
    'An activated hardware H.264 encoder did not declare asynchronous processing');
  Check(HardwareEncoderEventDrivenCount = HardwareEncoderCount,
    'An asynchronous hardware H.264 encoder did not expose its event generator');
  WriteLn('Hardware H.264 encoder activation: ',
    HardwareEncoderActivatedCount, '/', HardwareEncoderCount,
    ' activated, ', HardwareEncoderAsyncCount, ' asynchronous, ',
    HardwareEncoderEventDrivenCount, ' event-driven');
  Check(TryProbeHardwareH264EncoderStreaming(HardwareEncoderCount,
    HardwareEncoderStreamingCount, HardwareEncoderOutputCount,
    HardwareEncoderDrainCount, nil, DiscoveryError), DiscoveryError);
  Check(HardwareEncoderStreamingCount = HardwareEncoderCount,
    'A hardware H.264 encoder did not enter its NeedInput streaming state');
  WriteLn('Hardware H.264 encoder streaming readiness: ',
    HardwareEncoderStreamingCount, '/', HardwareEncoderCount,
    ' reached NeedInput');
  Check(HardwareEncoderOutputCount >= HardwareEncoderCount,
    'A hardware H.264 encoder produced no synthetic-frame output');
  Check(HardwareEncoderDrainCount = HardwareEncoderCount,
    'A hardware H.264 encoder did not complete its drain contract');
  WriteLn('Hardware H.264 synthetic frame: ', HardwareEncoderOutputCount,
    '/', HardwareEncoderCount, ' produced output, ',
    HardwareEncoderDrainCount, ' drained');

  MediaFoundationStarted := False;
  ComStatus := CoInitializeEx(nil, COINIT_MULTITHREADED);
  Check((ComStatus >= 0) or (Cardinal(ComStatus) = Cardinal(RPC_E_CHANGED_MODE)),
    'CoInitializeEx failed');
  try
    CheckHResult(MFStartup(MF_VERSION, MFSTARTUP_FULL), 'MFStartup');
    MediaFoundationStarted := True;
    if HardwareEncoderCount > 0 then
    begin
      Check(TryActivateFirstHardwareH264Encoder(HardwareActivate, Transform,
        DiscoveryError), DiscoveryError);
      try
        Check(ConfigureH264EncoderForRealtime(Transform, CodecConfiguration),
          'Hardware encoder low-latency ICodecAPI configuration failed: ' +
          DescribeH264RealtimeCodecConfiguration(CodecConfiguration));
        Check(CodecConfiguration.CodecApiAvailable,
          'Hardware encoder did not expose ICodecAPI');
        Check(CodecConfiguration.LowLatencySupported and
          CodecConfiguration.LowLatencyApplied,
          'Hardware encoder did not retain low-latency mode');
        WriteLn('Hardware H.264 real-time configuration: ',
          DescribeH264RealtimeCodecConfiguration(CodecConfiguration));
      finally
        Transform := nil;
        HardwareActivate.ShutdownObject;
        HardwareActivate := nil;
      end;
    end;
    CheckHResult(CoCreateInstance(CLSID_CMSH264EncoderMFT, nil,
      CLSCTX_INPROC_SERVER, IMFTransform, Transform),
      'CoCreateInstance(CMSH264EncoderMFT)');
    CheckHResult(Transform.GetStreamCount(InputStreams, OutputStreams),
      'IMFTransform.GetStreamCount');
    Check((InputStreams = 1) and (OutputStreams = 1),
      'H.264 encoder stream count is not 1 input / 1 output');
    CheckHResult(Transform.GetAttributes(Attributes),
      'Encoder IMFTransform.GetAttributes');
    CheckHResult(Attributes.SetUINT32(MF_LOW_LATENCY, 1),
      'Encoder SetUINT32(MF_LOW_LATENCY)');
    CheckHResult(Attributes.GetUINT32(MF_LOW_LATENCY, LowLatency),
      'Encoder GetUINT32(MF_LOW_LATENCY)');
    Check(LowLatency = 1, 'Encoder low-latency attribute was not retained');
    Attributes := nil;
    Transform := nil;
    CheckHResult(CoCreateInstance(CLSID_CMSH264DecoderMFT, nil,
      CLSCTX_INPROC_SERVER, IMFTransform, Transform),
      'CoCreateInstance(CMSH264DecoderMFT)');
    CheckHResult(Transform.GetStreamCount(InputStreams, OutputStreams),
      'Decoder IMFTransform.GetStreamCount');
    Check((InputStreams = 1) and (OutputStreams = 1),
      'H.264 decoder stream count is not 1 input / 1 output');
    CheckHResult(Transform.GetAttributes(Attributes),
      'Decoder IMFTransform.GetAttributes');
    CheckHResult(Attributes.SetUINT32(MF_LOW_LATENCY, 1),
      'Decoder SetUINT32(MF_LOW_LATENCY)');
    CheckHResult(Attributes.GetUINT32(MF_LOW_LATENCY, LowLatency),
      'Decoder GetUINT32(MF_LOW_LATENCY)');
    Check(LowLatency = 1, 'Decoder low-latency attribute was not retained');
    Attributes := nil;
    WriteLn('LetsAssist Media Foundation Pascal binding: OK');
  finally
    Transform := nil;
    if MediaFoundationStarted then
      CheckHResult(MFShutdown, 'MFShutdown');
    if ComStatus >= 0 then
      CoUninitialize;
  end;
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
