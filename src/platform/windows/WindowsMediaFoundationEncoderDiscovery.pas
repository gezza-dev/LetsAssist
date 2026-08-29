unit WindowsMediaFoundationEncoderDiscovery;

{$mode objfpc}{$H+}
{$interfaces com}
{$pointermath on}

interface

uses
  MediaFoundationMinimal,
  SysUtils,
  Windows;

type
  IHardwareH264ProbeOutputSink = interface
    ['{0F6EAB30-4422-4D7C-87CE-AAC85BC989DD}']
    procedure ConsumeHardwareH264Output(AEncoderIndex: DWORD;
      const AData: TBytes);
  end;

function TryDiscoverHardwareH264Encoders(out ACount: DWORD;
  out AError: string): Boolean;
function TryProbeHardwareH264Encoders(out AEnumeratedCount,
  AActivatedCount, AAsyncCount, AEventDrivenCount: DWORD;
  out AError: string): Boolean;
function TryProbeHardwareH264EncoderStreaming(out AEnumeratedCount,
  AStreamingCount, AOutputCount, ADrainCount: DWORD;
  const AOutputSink: IHardwareH264ProbeOutputSink;
  out AError: string): Boolean;
function TryActivateFirstHardwareH264Encoder(out AActivate: IMFActivate;
  out ATransform: IMFTransform; out AError: string): Boolean;

implementation

uses
  ActiveX;

const
  PROBE_WIDTH = 1280;
  PROBE_HEIGHT = 720;
  PROBE_FRAME_COUNT = 6;
  PROBE_FRAME_RATE = 30;
  PROBE_BITRATE = 2000000;
  MFVideoInterlace_Progressive = 2;

function ConfigureProbeMediaTypes(const ATransform: IMFTransform;
  out AError: string): Boolean;
var
  InputType: IMFMediaType;
  OutputType: IMFMediaType;
  Status: HRESULT;
begin
  Result := False;
  Status := MFCreateMediaType(OutputType);
  if Status >= 0 then
    Status := OutputType.SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  if Status >= 0 then
    Status := OutputType.SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
  if Status >= 0 then
    Status := OutputType.SetUINT32(MF_MT_AVG_BITRATE, PROBE_BITRATE);
  if Status >= 0 then
    Status := OutputType.SetUINT32(MF_MT_INTERLACE_MODE,
      MFVideoInterlace_Progressive);
  if Status >= 0 then
    Status := OutputType.SetUINT64(MF_MT_FRAME_SIZE,
      PackRatio(PROBE_WIDTH, PROBE_HEIGHT));
  if Status >= 0 then
    Status := OutputType.SetUINT64(MF_MT_FRAME_RATE,
      PackRatio(PROBE_FRAME_RATE, 1));
  if Status >= 0 then
    Status := OutputType.SetUINT64(MF_MT_PIXEL_ASPECT_RATIO, PackRatio(1, 1));
  if Status >= 0 then
    Status := ATransform.SetOutputType(0, OutputType, 0);
  if Status < 0 then
  begin
    AError := Format('hardware H.264 output-type configuration failed: 0x%.8x',
      [Cardinal(Status)]);
    Exit;
  end;

  Status := MFCreateMediaType(InputType);
  if Status >= 0 then
    Status := InputType.SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  if Status >= 0 then
    Status := InputType.SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);
  if Status >= 0 then
    Status := InputType.SetUINT32(MF_MT_INTERLACE_MODE,
      MFVideoInterlace_Progressive);
  if Status >= 0 then
    Status := InputType.SetUINT64(MF_MT_FRAME_SIZE,
      PackRatio(PROBE_WIDTH, PROBE_HEIGHT));
  if Status >= 0 then
    Status := InputType.SetUINT64(MF_MT_FRAME_RATE,
      PackRatio(PROBE_FRAME_RATE, 1));
  if Status >= 0 then
    Status := InputType.SetUINT64(MF_MT_PIXEL_ASPECT_RATIO, PackRatio(1, 1));
  if Status >= 0 then
    Status := InputType.SetUINT32(MF_MT_DEFAULT_STRIDE, PROBE_WIDTH);
  if Status >= 0 then
    Status := ATransform.SetInputType(0, InputType, 0);
  if Status < 0 then
  begin
    AError := Format('hardware NV12 input-type configuration failed: 0x%.8x',
      [Cardinal(Status)]);
    Exit;
  end;
  Result := True;
end;

function CreateProbeInputSample(AFrameNumber: Cardinal;
  out ASample: IMFSample;
  out AError: string): Boolean;
var
  Buffer: IMFMediaBuffer;
  BufferData: PByte;
  BufferSize: DWORD;
  LumaSize: DWORD;
  MaximumLength: DWORD;
  Status: HRESULT;
begin
  Result := False;
  AError := '';
  BufferSize := PROBE_WIDTH * PROBE_HEIGHT * 3 div 2;
  LumaSize := PROBE_WIDTH * PROBE_HEIGHT;
  Status := MFCreateMemoryBuffer(BufferSize, Buffer);
  if Status >= 0 then
  begin
    BufferData := nil;
    MaximumLength := 0;
    Status := Buffer.Lock(BufferData, @MaximumLength, nil);
  end;
  if Status >= 0 then
  begin
    if MaximumLength < BufferSize then
    begin
      Buffer.Unlock;
      Status := E_FAIL;
    end
    else
    begin
      FillChar(BufferData^, LumaSize, 96);
      FillChar(BufferData[LumaSize], BufferSize - LumaSize, 128);
      Status := Buffer.Unlock;
    end;
  end;
  if Status >= 0 then
    Status := Buffer.SetCurrentLength(BufferSize);
  if Status >= 0 then
    Status := MFCreateSample(ASample);
  if Status >= 0 then
    Status := ASample.AddBuffer(Buffer);
  if Status >= 0 then
    Status := ASample.SetSampleTime(Int64(AFrameNumber) *
      (10000000 div PROBE_FRAME_RATE));
  if Status >= 0 then
    Status := ASample.SetSampleDuration(10000000 div PROBE_FRAME_RATE);
  if Status < 0 then
  begin
    AError := Format('synthetic NV12 sample creation failed: 0x%.8x',
      [Cardinal(Status)]);
    Exit;
  end;
  Result := True;
end;

function ConsumeProbeOutput(const ATransform: IMFTransform;
  out AData: TBytes; out AError: string): Boolean;
var
  Buffer: IMFMediaBuffer;
  BufferData: PByte;
  BufferSize: DWORD;
  OutputData: TMftOutputDataBuffer;
  OutputInfo: TMftOutputStreamInfo;
  RevisedOutputType: IMFMediaType;
  OutputSample: IMFSample;
  Status: DWORD;
  TransformStatus: HRESULT;
  TransformProvidesSample: Boolean;
begin
  Result := False;
  SetLength(AData, 0);
  AError := '';
  OutputData := Default(TMftOutputDataBuffer);
  OutputInfo := Default(TMftOutputStreamInfo);
  TransformStatus := ATransform.GetOutputStreamInfo(0, OutputInfo);
  if TransformStatus < 0 then
  begin
    AError := Format('output stream info failed: 0x%.8x',
      [Cardinal(TransformStatus)]);
    Exit;
  end;
  TransformProvidesSample :=
    (OutputInfo.Flags and MFT_OUTPUT_STREAM_PROVIDES_SAMPLES) <> 0;
  if not TransformProvidesSample then
  begin
    BufferSize := OutputInfo.Size;
    if BufferSize = 0 then
      BufferSize := PROBE_WIDTH * PROBE_HEIGHT * 4;
    TransformStatus := MFCreateMemoryBuffer(BufferSize, Buffer);
    if TransformStatus >= 0 then
      TransformStatus := MFCreateSample(OutputSample);
    if TransformStatus >= 0 then
      TransformStatus := OutputSample.AddBuffer(Buffer);
    if TransformStatus >= 0 then
      OutputData.Sample := Pointer(OutputSample);
  end;
  if TransformStatus >= 0 then
  begin
    Status := 0;
    TransformStatus := ATransform.ProcessOutput(0, 1, OutputData, Status);
  end;
  if IsMediaFoundationResult(TransformStatus,
    MF_E_TRANSFORM_STREAM_CHANGE_VALUE) then
  begin
    RevisedOutputType := nil;
    TransformStatus := ATransform.GetOutputAvailableType(0, 0,
      RevisedOutputType);
    if TransformStatus >= 0 then
      TransformStatus := ATransform.SetOutputType(0, RevisedOutputType, 0);
    if TransformStatus < 0 then
    begin
      AError := Format('output stream-change negotiation failed: 0x%.8x',
        [Cardinal(TransformStatus)]);
      Exit;
    end;
    SetLength(AData, 0);
    Exit(True);
  end;
  if TransformStatus < 0 then
  begin
    AError := Format('ProcessOutput failed: 0x%.8x',
      [Cardinal(TransformStatus)]);
    Exit;
  end;
  if TransformProvidesSample then
  begin
    if OutputData.Sample = nil then
    begin
      AError := 'ProcessOutput returned no sample';
      Exit;
    end;
    Pointer(OutputSample) := OutputData.Sample;
    OutputData.Sample := nil;
  end;
  TransformStatus := OutputSample.ConvertToContiguousBuffer(Buffer);
  if TransformStatus >= 0 then
    TransformStatus := Buffer.GetCurrentLength(BufferSize);
  if (TransformStatus < 0) or (BufferSize = 0) then
  begin
    AError := Format('encoded H.264 output is empty or unreadable: 0x%.8x',
      [Cardinal(TransformStatus)]);
    Exit;
  end;
  BufferData := nil;
  TransformStatus := Buffer.Lock(BufferData, nil, nil);
  if TransformStatus < 0 then
  begin
    AError := Format('encoded H.264 output lock failed: 0x%.8x',
      [Cardinal(TransformStatus)]);
    Exit;
  end;
  try
    SetLength(AData, BufferSize);
    Move(BufferData^, AData[0], BufferSize);
  finally
    Buffer.Unlock;
  end;
  Result := True;
end;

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

function TryActivateFirstHardwareH264Encoder(out AActivate: IMFActivate;
  out ATransform: IMFTransform; out AError: string): Boolean;
var
  ActivateArray: Pointer;
  ActivatePointer: Pointer;
  Count: DWORD;
  OutputType: TMftRegisterTypeInfo;
  Status: HRESULT;
  TransformPointer: Pointer;
begin
  Result := False;
  AActivate := nil;
  ATransform := nil;
  AError := '';
  ActivateArray := nil;
  Count := 0;
  OutputType.MajorType := MFMediaType_Video;
  OutputType.Subtype := MFVideoFormat_H264;
  Status := MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER,
    MFT_ENUM_FLAG_HARDWARE or MFT_ENUM_FLAG_SORTANDFILTER,
    nil, @OutputType, ActivateArray, Count);
  if Status < 0 then
  begin
    AError := Format('Hardware H.264 encoder enumeration failed: 0x%.8x',
      [Cardinal(Status)]);
    Exit;
  end;
  try
    if Count = 0 then
    begin
      AError := 'No Media Foundation hardware H.264 encoder is available';
      Exit;
    end;
    ActivatePointer := PPointer(ActivateArray)^;
    if ActivatePointer = nil then
    begin
      AError := 'First hardware H.264 activation object is nil';
      Exit;
    end;
    Pointer(AActivate) := ActivatePointer;
    AActivate._AddRef;
    TransformPointer := nil;
    Status := AActivate.ActivateObject(IMFTransform, TransformPointer);
    if Status < 0 then
    begin
      AError := Format('First hardware H.264 encoder activation failed: 0x%.8x',
        [Cardinal(Status)]);
      AActivate := nil;
      Exit;
    end;
    Pointer(ATransform) := TransformPointer;
    Result := True;
  finally
    ReleaseActivateArray(ActivateArray, Count);
  end;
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

function TryProbeHardwareH264EncoderStreaming(out AEnumeratedCount,
  AStreamingCount, AOutputCount, ADrainCount: DWORD;
  const AOutputSink: IHardwareH264ProbeOutputSink;
  out AError: string): Boolean;
var
  Activate: IMFActivate;
  ActivateArray: Pointer;
  ActivatePointer: Pointer;
  Attributes: IMFAttributes;
  ComInitialized: Boolean;
  ComStatus: HRESULT;
  Deadline: QWord;
  Drained: Boolean;
  EncoderIndex: DWORD;
  EventGenerator: IMFMediaEventGenerator;
  EventType: DWORD;
  FrameNumber: Cardinal;
  NeedInput: Boolean;
  MediaEvent: IMFMediaEvent;
  MediaFoundationStarted: Boolean;
  OutputData: TBytes;
  OutputFailure: Boolean;
  OutputReceived: Boolean;
  SubmissionComplete: Boolean;
  OutputType: TMftRegisterTypeInfo;
  Status: HRESULT;
  SyntheticSample: IMFSample;
  Transform: IMFTransform;
  TransformPointer: Pointer;
begin
  Result := False;
  AEnumeratedCount := 0;
  AStreamingCount := 0;
  AOutputCount := 0;
  ADrainCount := 0;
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
    Status := MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER,
      MFT_ENUM_FLAG_HARDWARE or MFT_ENUM_FLAG_SORTANDFILTER,
      nil, @OutputType, ActivateArray, AEnumeratedCount);
    if Status < 0 then
    begin
      AError := Format('Hardware H.264 encoder enumeration failed: 0x%.8x',
        [Cardinal(Status)]);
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
        SyntheticSample := nil;
        Transform := nil;
        try
          Status := Activate.ActivateObject(IMFTransform, TransformPointer);
          if Status < 0 then
          begin
            AError := Format('Hardware H.264 encoder %d activation failed: 0x%.8x',
              [EncoderIndex, Cardinal(Status)]);
            Exit;
          end;
          Pointer(Transform) := TransformPointer;
          Status := Transform.GetAttributes(Attributes);
          if Status >= 0 then
            Status := Attributes.SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK, 1);
          if Status >= 0 then
            Status := Attributes.SetUINT32(MF_LOW_LATENCY, 1);
          if Status < 0 then
          begin
            AError := Format('Hardware H.264 encoder %d setup failed: 0x%.8x',
              [EncoderIndex, Cardinal(Status)]);
            Exit;
          end;
          if not ConfigureProbeMediaTypes(Transform, AError) then
          begin
            AError := Format('Hardware H.264 encoder %d %s',
              [EncoderIndex, AError]);
            Exit;
          end;
          Status := Transform.QueryInterface(IMFMediaEventGenerator,
            EventGenerator);
          if Status >= 0 then
            Status := Transform.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
          if Status >= 0 then
            Status := Transform.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
          if Status < 0 then
          begin
            AError := Format('Hardware H.264 encoder %d stream start failed: 0x%.8x',
              [EncoderIndex, Cardinal(Status)]);
            Exit;
          end;
          OutputReceived := False;
          OutputFailure := False;
          SubmissionComplete := False;
          { Submit a short sequence. A single output sample is not sufficient
            to validate SPS/PPS, key-frame packaging, or decoder priming. }
          for FrameNumber := 0 to PROBE_FRAME_COUNT - 1 do
          begin
            NeedInput := False;
            Deadline := GetTickCount64 + 2000;
            repeat
              MediaEvent := nil;
              Status := EventGenerator.GetEvent(MF_EVENT_FLAG_NO_WAIT, MediaEvent);
              if Status >= 0 then
              begin
                EventType := ME_TRANSFORM_UNKNOWN;
                Status := MediaEvent.GetType(EventType);
                MediaEvent := nil;
                if Status < 0 then
                  Break;
                if EventType = ME_TRANSFORM_NEED_INPUT then
                begin
                  NeedInput := True;
                  if FrameNumber = 0 then
                    Inc(AStreamingCount);
                end
                else if EventType = ME_TRANSFORM_HAVE_OUTPUT then
                begin
                  if not ConsumeProbeOutput(Transform, OutputData, AError) then
                  begin
                    OutputFailure := True;
                    Break;
                  end;
                  if Length(OutputData) > 0 then
                  begin
                    if Assigned(AOutputSink) then
                      AOutputSink.ConsumeHardwareH264Output(EncoderIndex,
                        OutputData);
                    OutputReceived := True;
                    Inc(AOutputCount);
                  end;
                  SetLength(OutputData, 0);
                end;
              end
              else if not IsMediaFoundationResult(Status,
                MF_E_NO_EVENTS_AVAILABLE_VALUE) then
                Break
              else
                Sleep(1);
            until NeedInput or OutputFailure or (GetTickCount64 >= Deadline);
            if OutputFailure then
              Break;
            if not NeedInput then
            begin
              AError := Format(
                'Hardware H.264 encoder %d produced no NeedInput event for frame %d within 2000 ms',
                [EncoderIndex, FrameNumber]);
              Break;
            end;
            if not CreateProbeInputSample(FrameNumber, SyntheticSample, AError) then
            begin
              AError := Format('Hardware H.264 encoder %d %s',
                [EncoderIndex, AError]);
              Break;
            end;
            Status := Transform.ProcessInput(0, SyntheticSample, 0);
            SyntheticSample := nil;
            if Status < 0 then
            begin
              AError := Format(
                'Hardware H.264 encoder %d input submission for frame %d failed: 0x%.8x',
                [EncoderIndex, FrameNumber, Cardinal(Status)]);
              Break;
            end;
          end;
          if not OutputFailure then
            SubmissionComplete := True;
          if OutputFailure or not SubmissionComplete then
            Exit;
          Status := Transform.ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
          if Status >= 0 then
            Status := Transform.ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN, 0);
          if Status < 0 then
          begin
            AError := Format(
              'Hardware H.264 encoder %d input/drain submission failed: 0x%.8x',
              [EncoderIndex, Cardinal(Status)]);
            Exit;
          end;
          Drained := False;
          OutputReceived := False;
          Deadline := GetTickCount64 + 5000;
          repeat
            Status := EventGenerator.GetEvent(MF_EVENT_FLAG_NO_WAIT, MediaEvent);
            if Status >= 0 then
            begin
              EventType := ME_TRANSFORM_UNKNOWN;
              Status := MediaEvent.GetType(EventType);
              MediaEvent := nil;
              if Status < 0 then
                Break;
              if EventType = ME_TRANSFORM_HAVE_OUTPUT then
              begin
                if not ConsumeProbeOutput(Transform, OutputData,
                  AError) then
                begin
                  AError := Format('Hardware H.264 encoder %d %s',
                    [EncoderIndex, AError]);
                  Exit;
                end;
                if Length(OutputData) > 0 then
                begin
                  if Assigned(AOutputSink) then
                    AOutputSink.ConsumeHardwareH264Output(EncoderIndex,
                      OutputData);
                  OutputReceived := True;
                  Inc(AOutputCount);
                end;
                SetLength(OutputData, 0);
              end
              else if EventType = ME_TRANSFORM_DRAIN_COMPLETE then
              begin
                Drained := True;
                Inc(ADrainCount);
              end;
            end
            else if not IsMediaFoundationResult(Status,
              MF_E_NO_EVENTS_AVAILABLE_VALUE) then
              Break
            else
              Sleep(1);
          until (OutputReceived and Drained) or (GetTickCount64 >= Deadline);
          if not OutputReceived then
          begin
            AError := Format(
              'Hardware H.264 encoder %d produced no H.264 output within 5000 ms',
              [EncoderIndex]);
            Exit;
          end;
          if not Drained then
          begin
            AError := Format(
              'Hardware H.264 encoder %d produced no DrainComplete event within 5000 ms',
              [EncoderIndex]);
            Exit;
          end;
        finally
          if Assigned(Transform) then
          begin
            Transform.ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
            Transform.ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
          end;
          MediaEvent := nil;
          SyntheticSample := nil;
          SetLength(OutputData, 0);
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
