program HevcProbe;
{$mode objfpc}{$H+}{$interfaces com}{$pointermath on}

uses Classes, SysUtils, Variants, ActiveX, Windows, fpjson, MediaFoundationMinimal,
  WindowsMediaFoundationCodecApi;

const
{$IFDEF HEVC_PROBE_H264_SELFTEST}
  HEVC: TGUID = '{34363248-0000-0010-8000-00AA00389B71}';
  ProbeProfile = 66;
{$ELSE}
  HEVC: TGUID = '{43564548-0000-0010-8000-00AA00389B71}';
  ProbeProfile = 1;
{$ENDIF}
  DecoderCategory: TGUID = '{D6C02D4B-6833-45B4-971A-05A4B04BAB91}';
  FriendlyName: TGUID = '{314FFBAE-5B41-4C95-9C19-4E7D586FACE3}';
  TransformClsid: TGUID = '{6821C42B-65A4-4E82-99BC-9A88205ECD0C}';
  HardwareUrl: TGUID = '{2FB866AC-B078-4942-AB6C-003D05CDA674}';
  SequenceHeader: TGUID = '{3C036DE7-3AD0-4C9E-9216-EE6D6AC21CB3}';
  VideoProfile: TGUID = '{AD76A80B-2D5C-4E0B-B375-64E520137036}';
  MinimumAperture: TGUID = '{D7388766-18FE-48C6-A177-EE894867C8C4}';
  GeometricAperture: TGUID = '{66758743-7E5F-400D-980A-AA8596C85696}';
  FixtureMagic: QWord = $3142525043564548; // HEVCPRB1, little endian
  Frames = 8;
  RateControlMode: TGUID = '{1C0608E9-370C-4710-8A58-CB6181C42423}';

type TChunks = array of TBytes;
  TVideoArea = packed record
    XFraction: Word; X: SmallInt; YFraction: Word; Y: SmallInt;
    Width, Height: LongInt;
  end;

var Report: TJSONObject;
  DynamicMode: string;
  DecodeStream: Boolean;

procedure Check(H: HRESULT; const Step: string);
begin
  if H < 0 then raise Exception.CreateFmt('%s: HRESULT 0x%.8x', [Step, Cardinal(H)]);
end;

function AttrText(A: IMFAttributes; const Key: TGUID): string;
var P: PWideChar; N: DWORD;
begin
  Result := ''; P := nil;
  if A.GetAllocatedString(Key, P, N) >= 0 then
    try Result := UTF8Encode(UnicodeString(P)); finally CoTaskMemFree(P); end;
end;

procedure InspectProperty(const T: IMFTransform; const Stage: string;
  const Key: TGUID; Requested: Cardinal; Apply: Boolean);
var Api: ICodecAPI; Detail: TJSONObject; Value: OleVariant; HR: HRESULT;
  Supported: Boolean;
  procedure ReadValue(const Name: string);
  begin
    Value := Unassigned;
    HR := Api.GetValue(@Key,@TVarData(Value));
    Detail.Add(Name+'_hresult',Format('0x%.8x',[Cardinal(HR)]));
    if HR = S_OK then
    begin
      Detail.Add(Name+'_variant_type',Integer(VarType(Value)));
      if VarType(Value)=varLongWord then
      begin
        Detail.Add(Name+'_value',Int64(TVarData(Value).VLongWord));
        if Pos('bitrate_',Stage)=1 then
          Detail.Add(Name+'_bps',Int64(TVarData(Value).VLongWord));
      end;
    end;
  end;
begin
  Detail := TJSONObject.Create; Report.Add(Stage,Detail);
  HR := T.QueryInterface(ICodecAPI,Api);
  Detail.Add('query_interface_hresult',Format('0x%.8x',[Cardinal(HR)]));
  if HR <> S_OK then Exit;
  HR := Api.IsSupported(@Key);
  Supported := HR=S_OK;
  Detail.Add('supported_hresult',Format('0x%.8x',[Cardinal(HR)]));
  Detail.Add('modifiable_hresult',Format('0x%.8x',[
    Cardinal(Api.IsModifiable(@Key))]));
  ReadValue('before');
  if Apply and Supported then
  begin
    Detail.Add('requested_value',Int64(Requested));
    if Pos('bitrate_',Stage)=1 then Detail.Add('requested_bps',Int64(Requested));
    Value := Unassigned;
    TVarData(Value).VType := varLongWord;
    TVarData(Value).VLongWord := Requested;
    // IsModifiable is recorded, but this isolated probe also tries SetValue.
    HR := Api.SetValue(@Key,@TVarData(Value));
    Detail.Add('set_hresult',Format('0x%.8x',[Cardinal(HR)]));
    ReadValue('after');
  end;
end;

procedure InspectBitrate(const T: IMFTransform; const Stage: string;
  Requested: Cardinal);
begin
  InspectProperty(T,'bitrate_'+Stage,CODECAPI_AVEncCommonMeanBitRate,
    Requested,Requested<>0);
end;

function Metadata(A: IMFActivate; Index: Integer): TJSONObject;
var Id: TGUID;
begin
  Result := TJSONObject.Create;
  Result.Add('index', Index);
  Result.Add('name', AttrText(A, FriendlyName));
  if A.GetGUID(TransformClsid, Id) >= 0 then Result.Add('clsid', GUIDToString(Id));
  Result.Add('hardware_mft', AttrText(A, HardwareUrl) <> '');
  Result.Add('hardware_url', AttrText(A, HardwareUrl));
end;

function Enumerate(Encode: Boolean): TJSONArray;
var Category: TGUID; Filter: TMftRegisterTypeInfo;
  Items, P: Pointer; Count, I: DWORD; A: IMFActivate;
begin
  Result := TJSONArray.Create; Items := nil; Count := 0;
  Filter.MajorType := MFMediaType_Video; Filter.Subtype := HEVC;
  if Encode then Category := MFT_CATEGORY_VIDEO_ENCODER else Category := DecoderCategory;
  if Encode then Check(MFTEnumEx(Category, $3F, nil, @Filter, Items, Count), 'enumerate encoders')
  else Check(MFTEnumEx(Category, $3F, @Filter, nil, Items, Count), 'enumerate decoders');
  try
    for I := 0 to Count do
    begin
      if I = Count then Break;
      P := PPointer(PtrUInt(Items) + I * SizeOf(Pointer))^;
      Pointer(A) := P; A._AddRef;
      try Result.Add(Metadata(A, I)); finally A := nil; end;
    end;
  finally
    for I := 0 to Count do
    begin
      if I = Count then Break;
      P := PPointer(PtrUInt(Items) + I * SizeOf(Pointer))^;
      if P <> nil then IUnknown(P)._Release;
    end;
    CoTaskMemFree(Items);
  end;
end;

function Activate(Encode: Boolean; Index: Integer; out A: IMFActivate): IMFTransform;
var Category: TGUID; Filter: TMftRegisterTypeInfo; Items, P: Pointer; Count, I: DWORD;
begin
  Result := nil; Items := nil; Count := 0;
  Filter.MajorType := MFMediaType_Video; Filter.Subtype := HEVC;
  if Encode then Category := MFT_CATEGORY_VIDEO_ENCODER else Category := DecoderCategory;
  if Encode then Check(MFTEnumEx(Category, $3F, nil, @Filter, Items, Count), 'enumerate')
  else Check(MFTEnumEx(Category, $3F, @Filter, nil, Items, Count), 'enumerate');
  try
    if (Index < 0) or (Index >= Integer(Count)) then raise Exception.Create('MFT index unavailable');
    P := PPointer(PtrUInt(Items) + Index * SizeOf(Pointer))^;
    Pointer(A) := P; A._AddRef;
    Report.Add('transform', Metadata(A, Index));
    P := nil; Check(A.ActivateObject(IMFTransform, P), 'activate');
    Pointer(Result) := P;
    Report.Add('activated', True);
  finally
    for I := 0 to Count do
    begin
      if I = Count then Break;
      P := PPointer(PtrUInt(Items) + I * SizeOf(Pointer))^;
      if P <> nil then IUnknown(P)._Release;
    end;
    CoTaskMemFree(Items);
  end;
end;

function MediaType(const Subtype: TGUID; W, H: DWORD): IMFMediaType;
begin
  Check(MFCreateMediaType(Result), 'create media type');
  Check(Result.SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video), 'major type');
  Check(Result.SetGUID(MF_MT_SUBTYPE, Subtype), 'subtype');
  Check(Result.SetUINT64(MF_MT_FRAME_SIZE, PackRatio(W,H)), 'frame size');
  Check(Result.SetUINT64(MF_MT_FRAME_RATE, PackRatio(30,1)), 'frame rate');
  Check(Result.SetUINT64(MF_MT_PIXEL_ASPECT_RATIO, PackRatio(1,1)), 'pixel ratio');
  Check(Result.SetUINT32(MF_MT_INTERLACE_MODE, 2), 'progressive');
end;

function Sample(const Data: TBytes; Number: Integer): IMFSample;
var B: IMFMediaBuffer; P: PByte;
begin
  Check(MFCreateMemoryBuffer(Length(Data), B), 'input buffer');
  Check(B.Lock(P, nil, nil), 'input lock');
  try Move(Data[0], P^, Length(Data)); finally B.Unlock; end;
  Check(B.SetCurrentLength(Length(Data)), 'input length');
  Check(MFCreateSample(Result), 'input sample');
  Check(Result.AddBuffer(B), 'input AddBuffer');
  Check(Result.SetSampleTime(Int64(Number) * 333333), 'timestamp');
  Check(Result.SetSampleDuration(333333), 'duration');
end;

function Pattern(W,H: Integer): TBytes;
var X,Y: Integer;
begin
  SetLength(Result, W*H*3 div 2);
  FillChar(Result[W*H], W*H div 2, 128);
  for Y := 0 to H-1 do for X := 0 to W-1 do
    Result[Y*W+X] := 48 + 48*Ord(X >= W div 2) + 96*Ord(Y >= H div 2);
end;

procedure DecoderOutput(T: IMFTransform);
var MT: IMFMediaType; I: DWORD; Subtype: TGUID;
begin
  I := 0;
  while T.GetOutputAvailableType(0, I, MT) >= 0 do
  begin
    if (MT.GetGUID(MF_MT_SUBTYPE, Subtype) >= 0) and IsEqualGUID(Subtype, MFVideoFormat_NV12) then
    begin Check(T.SetOutputType(0, MT, 0), 'decoder NV12 output'); Exit; end;
    Inc(I); MT := nil;
    if I > 128 then Break;
  end;
  raise Exception.Create('No CPU-readable NV12 output type offered');
end;

function Pull(T: IMFTransform; Encode: Boolean; W,H: DWORD; out Bytes: TBytes;
  out Timestamp: Int64): Boolean;
var Info: TMftOutputStreamInfo; OutBuf: TMftOutputDataBuffer;
  Owned, Output: IMFSample; B: IMFMediaBuffer; MT: IMFMediaType;
  Flags,N: DWORD; HR: HRESULT; P: PByte;
begin
  Result := False; Bytes := nil; Timestamp := -1;
  Check(T.GetOutputStreamInfo(0, Info), 'output info');
  OutBuf := Default(TMftOutputDataBuffer);
  if (Info.Flags and MFT_OUTPUT_STREAM_PROVIDES_SAMPLES) = 0 then
  begin
    N := Info.Size; if N = 0 then N := W*H*4;
    if N > 128*1024*1024 then raise Exception.Create('Output allocation exceeds probe limit');
    Check(MFCreateMemoryBuffer(N, B), 'output buffer');
    Check(MFCreateSample(Owned), 'output sample');
    Check(Owned.AddBuffer(B), 'output AddBuffer'); OutBuf.Sample := Pointer(Owned);
  end;
  try
    HR := T.ProcessOutput(0,1,OutBuf,Flags);
    if (OutBuf.Sample <> nil) and (OutBuf.Sample <> Pointer(Owned)) then Pointer(Output) := OutBuf.Sample
    else Output := Owned;
    if IsMediaFoundationResult(HR, MF_E_TRANSFORM_NEED_MORE_INPUT_VALUE) then Exit;
    if IsMediaFoundationResult(HR, MF_E_TRANSFORM_STREAM_CHANGE_VALUE) then
    begin
      if not Encode then DecoderOutput(T)
      else begin Check(T.GetOutputAvailableType(0,0,MT), 'revised output'); Check(T.SetOutputType(0,MT,0), 'set revised output'); end;
      Exit(True);
    end;
    Check(HR, 'ProcessOutput');
    if not Assigned(Output) then raise Exception.Create('Output sample missing');
    if Output.GetSampleTime(Timestamp)<0 then Timestamp := -1;
    Check(Output.ConvertToContiguousBuffer(B), 'contiguous output');
    Check(B.GetCurrentLength(N), 'output length');
    if N > 128*1024*1024 then raise Exception.Create('Output exceeds probe limit');
    if N > 0 then
    begin
      Check(B.Lock(P,nil,nil), 'output lock');
      try SetLength(Bytes,N); Move(P^,Bytes[0],N); finally B.Unlock; end;
    end;
    Result := True;
  finally
    if OutBuf.Events <> nil then IUnknown(OutBuf.Events)._Release;
  end;
end;

procedure SaveFixture(const Path: string; W,H: DWORD; const Header: TBytes; const Packets: TChunks);
var F: TFileStream; Magic: QWord; N: DWORD; I: Integer;
begin
  F := TFileStream.Create(Path, fmCreate);
  try
    Magic := FixtureMagic; F.WriteBuffer(Magic,8); F.WriteBuffer(W,4); F.WriteBuffer(H,4);
    N := Length(Header); F.WriteBuffer(N,4); if N > 0 then F.WriteBuffer(Header[0],N);
    N := Length(Packets); F.WriteBuffer(N,4);
    for I := 0 to High(Packets) do
    begin N := Length(Packets[I]); F.WriteBuffer(N,4); F.WriteBuffer(Packets[I][0],N); end;
  finally F.Free; end;
end;

procedure LoadFixture(const Path: string; out W,H: DWORD; out Header: TBytes; out Packets: TChunks);
var F: TFileStream; Magic: QWord; N,Count: DWORD; I: Integer;
begin
  F := TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    if F.Size > 64*1024*1024 then raise Exception.Create('Fixture exceeds 64 MiB');
    F.ReadBuffer(Magic,8); if Magic <> FixtureMagic then raise Exception.Create('Invalid fixture signature');
    F.ReadBuffer(W,4); F.ReadBuffer(H,4);
    if not (((W=1920) and (H=1080)) or ((W=3840) and (H=2160))) then raise Exception.Create('Unsupported fixture dimensions');
    F.ReadBuffer(N,4); if N > 1048576 then raise Exception.Create('Header too large');
    SetLength(Header,N); if N>0 then F.ReadBuffer(Header[0],N);
    F.ReadBuffer(Count,4);
    if (Count=0) or ((not DecodeStream) and (Count>64)) or (Count>2048) then
      raise Exception.Create('Invalid packet count');
    SetLength(Packets,Count);
    for I := 0 to Integer(Count)-1 do
    begin
      F.ReadBuffer(N,4); if (N=0) or (N>16*1024*1024) then raise Exception.Create('Invalid packet size');
      SetLength(Packets[I],N); F.ReadBuffer(Packets[I][0],N);
    end;
    if F.Position <> F.Size then raise Exception.Create('Trailing fixture bytes');
  finally F.Free; end;
end;

procedure Probe(Encode: Boolean; Index: Integer; W,H: DWORD; const Path: string);
var A: IMFActivate; T: IMFTransform; Attr: IMFAttributes; MT: IMFMediaType;
  Gen: IMFMediaEventGenerator; Ev: IMFMediaEvent; Async, EventType: DWORD;
  Data, Bytes, Header: TBytes; Input, Output: TChunks; S: IMFSample;
  Config: TH264RealtimeCodecConfiguration; HR, EventHR: HRESULT;
  Deadline, Started: QWord; I, Credits, Decoded: Integer; Ended, Drained: Boolean;
  TotalBytes: Int64;
  ControlsChanged: Boolean;
  FrameCount, LastChange, X, Y: Integer;
  PacketSizes: TJSONArray;
  PhaseFrames, Phase, Row, Left: Integer;
  OutputTime: Int64;
  PhaseBytes, SettledBytes: array[0..2] of Int64;
  PhasePackets: array[0..2] of Integer;
  UnassignedPackets: Integer;
  PhaseReport: TJSONObject;

  procedure ReceiveOutput;
  var J,X,Y,Expected: Integer; Stride, AreaBytes, CodedW, CodedH: DWORD;
    Size: QWord; Area: TVideoArea; HasArea: Boolean;
  begin
    if not Pull(T,Encode,W,H,Bytes,OutputTime) then Exit;
    if Length(Bytes)=0 then Exit;
    Inc(TotalBytes,Length(Bytes));
    if Encode and (DynamicMode='long') then
    begin
      if (OutputTime>=0) and (OutputTime<Int64(FrameCount)*333333) then
      begin
        Phase := OutputTime div (Int64(PhaseFrames)*333333);
        Inc(PhaseBytes[Phase],Length(Bytes)); Inc(PhasePackets[Phase]);
        if (OutputTime mod (Int64(PhaseFrames)*333333))>=60*333333 then
          Inc(SettledBytes[Phase],Length(Bytes));
      end
      else Inc(UnassignedPackets);
    end;
    if Encode then
    begin J := Length(Output); SetLength(Output,J+1); Output[J] := Copy(Bytes); end
    else
    begin
      Check(T.GetOutputCurrentType(0,MT), 'decoded type');
      Check(MT.GetUINT64(MF_MT_FRAME_SIZE,Size), 'decoded dimensions');
      CodedW := Size shr 32; CodedH := DWORD(Size);
      Area := Default(TVideoArea); Area.Width := W; Area.Height := H;
      HasArea := (MT.GetBlob(MinimumAperture,@Area,SizeOf(Area),AreaBytes)>=0) and (AreaBytes=SizeOf(Area));
      if not HasArea then
        HasArea := (MT.GetBlob(GeometricAperture,@Area,SizeOf(Area),AreaBytes)>=0) and (AreaBytes=SizeOf(Area));
      if not HasArea then begin Area := Default(TVideoArea); Area.Width := CodedW; Area.Height := CodedH; end;
      if (Area.Width<>Integer(W)) or (Area.Height<>Integer(H)) or
        (Area.X<0) or (Area.Y<0) or (Area.XFraction<>0) or (Area.YFraction<>0) or
        (QWord(Area.X)+W>CodedW) or (QWord(Area.Y)+H>CodedH) then
        raise Exception.CreateFmt('Decoded visible dimensions differ (coded %dx%d, visible %dx%d)',[CodedW,CodedH,Area.Width,Area.Height]);
      if Decoded=0 then begin Report.Add('decoded_coded_width',Integer(CodedW)); Report.Add('decoded_coded_height',Integer(CodedH)); end;
      Stride := CodedW; MT.GetUINT32(MF_MT_DEFAULT_STRIDE,Stride);
      if (Stride < CodedW) or (QWord(Stride)*(Area.Y+H) > QWord(Length(Bytes))) then raise Exception.Create('Unsupported decoded stride');
      if not DecodeStream then for J := 0 to 3 do
      begin
        X := Area.X + W div 4 + (J mod 2)*(W div 2); Y := Area.Y + H div 4 + (J div 2)*(H div 2);
        Expected := 48 + 48*(J mod 2) + 96*(J div 2);
        if Abs(Integer(Bytes[Y*Stride+X])-Expected)>20 then raise Exception.Create('Decoded synthetic luma pattern mismatch');
      end;
      Inc(Decoded);
    end;
  end;

  procedure Pump;
  var BeforeBytes: Int64; J: Integer;
  begin
    if Async <> 0 then
    begin
      Ev := nil; HR := Gen.GetEvent(MF_EVENT_FLAG_NO_WAIT,Ev);
      if IsMediaFoundationResult(HR,MF_E_NO_EVENTS_AVAILABLE_VALUE) then begin Sleep(1); Exit; end;
      Check(HR,'GetEvent'); Check(Ev.GetStatus(EventHR),'event status'); Check(EventHR,'async event');
      Check(Ev.GetType(EventType),'event type'); Ev := nil;
      case EventType of
        ME_TRANSFORM_NEED_INPUT: Inc(Credits);
        ME_TRANSFORM_HAVE_OUTPUT: ReceiveOutput;
        ME_TRANSFORM_DRAIN_COMPLETE: Drained := True;
      end;
    end
    else
      for J := 1 to 100 do
      begin BeforeBytes := TotalBytes; ReceiveOutput; if TotalBytes=BeforeBytes then Break; end;
  end;

begin
  PhaseFrames := 60;
  if DynamicMode='long' then PhaseFrames := 300;
  FillChar(PhaseBytes,SizeOf(PhaseBytes),0); FillChar(SettledBytes,SizeOf(SettledBytes),0);
  FillChar(PhasePackets,SizeOf(PhasePackets),0); UnassignedPackets := 0;
  if not Encode then LoadFixture(Path,W,H,Header,Input);
  if not (((W=1920) and (H=1080)) or ((W=3840) and (H=2160))) then raise Exception.Create('Probe supports 1080p and 4K only');
  Report.Add('width',Integer(W)); Report.Add('height',Integer(H));
  Report.Add('memory_path','CPU NV12; D3D11 zero-copy and actual decoder GPU use not tested');
  T := Activate(Encode,Index,A);
  try
    Async := 0;
    if T.GetAttributes(Attr)>=0 then
    begin
      Attr.GetUINT32(MF_TRANSFORM_ASYNC,Async);
      if Async<>0 then Check(Attr.SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK,1),'async unlock');
      Attr.SetUINT32(MF_LOW_LATENCY,1);
    end;
    Report.Add('asynchronous',Async<>0);
    if Async<>0 then Check(T.QueryInterface(IMFMediaEventGenerator,Gen),'event generator');
    if Encode then
    begin
      Config := Default(TH264RealtimeCodecConfiguration);
      if (DynamicMode='long') and (ProbeProfile=66) and (AttrText(A,HardwareUrl)='') then
        TrySetH264GopSize(T,H264_GOP_SIZE_FRAMES,Config.GopSizeAccepted)
      else ConfigureH264EncoderForRealtime(T,Config);
      if DynamicMode='cbr-before' then
      begin
        InspectProperty(T,'rate_control_before_types',RateControlMode,0,True);
        InspectBitrate(T,'initial_before_types',2000000);
      end;
      Report.Add('controls',DescribeH264RealtimeCodecConfiguration(Config));
      Report.Add('b_frames_bitstream_verified',False);
      Report.Add('force_keyframe_supported',SupportsH264ForcedKeyFrame(T));
      Report.Add('bitrate_change_supported',SupportsH264MeanBitRate(T));
      InspectBitrate(T,'before_types',0);
      MT := MediaType(HEVC,W,H); Check(MT.SetUINT32(MF_MT_AVG_BITRATE,2000000),'bitrate');
      if not ((DynamicMode='long') and (ProbeProfile=66)) then
        Check(MT.SetUINT32(VideoProfile,ProbeProfile),'profile');
      Check(T.SetOutputType(0,MT,0),'HEVC encoder output');
      MT := MediaType(MFVideoFormat_NV12,W,H); MT.SetUINT32(MF_MT_DEFAULT_STRIDE,W);
      Check(T.SetInputType(0,MT,0),'NV12 encoder input');
      Data := Pattern(W,H);
      FrameCount := Frames;
      if DynamicMode<>'' then FrameCount := 180;
      if DynamicMode='long' then FrameCount := PhaseFrames*3;
      SetLength(Input,FrameCount);
      for I := 0 to FrameCount-1 do Input[I] := Data;
    end
    else
    begin
      MT := MediaType(HEVC,W,H); MT.SetUINT32(VideoProfile,ProbeProfile);
      if Length(Header)>0 then MT.SetBlob(SequenceHeader,@Header[0],Length(Header));
      Check(T.SetInputType(0,MT,0),'HEVC decoder input'); DecoderOutput(T);
    end;
    Report.Add('configured',True);
    if Encode and (DynamicMode<>'') then
    begin
      Report.Add('dynamic_mode',DynamicMode);
      Report.Add('synthetic_duration_seconds',FrameCount div 30);
      InspectProperty(T,'rate_control',RateControlMode,0,DynamicMode='cbr');
      if (DynamicMode='initial') or (DynamicMode='cbr') then
        InspectBitrate(T,'initial_explicit',2000000);
    end;
    if Encode then InspectBitrate(T,'configured',0);
    Check(T.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING,0),'begin streaming');
    Check(T.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM,0),'start stream');
    Started := GetTickCount64; Deadline := Started+15000;
    if DynamicMode<>'' then Deadline := Started+60000;
    if DynamicMode='long' then Deadline := Started+180000;
    if DecodeStream then Deadline := Started+120000;
    LastChange := -1;
    I := 0; Credits := 0; Decoded := 0; TotalBytes := 0; Ended := False; Drained := False; ControlsChanged := False;
    while GetTickCount64 < Deadline do
    begin
      Pump;
      if (I < Length(Input)) and ((Async=0) or (Credits>0)) then
      begin
        if Encode and (DynamicMode='') and (I=4) and not ControlsChanged then
        begin
          ControlsChanged := True;
          Report.Add('force_keyframe_applied',TryForceH264KeyFrame(T));
          Report.Add('bitrate_change_applied',TrySetH264MeanBitRate(T,3000000));
          InspectBitrate(T,'streaming',3000000);
        end;
        if Encode and (DynamicMode<>'') then
        begin
          if (I<>LastChange) and ((I=PhaseFrames) or (I=PhaseFrames*2)) then
          begin
            LastChange := I;
            if I=PhaseFrames then InspectBitrate(T,'increase_frame_'+IntToStr(I),4000000)
            else InspectBitrate(T,'decrease_frame_'+IntToStr(I),1000000);
          end;
          // Identical moving texture sequence in each 60-frame phase.
          // Construct one frame at a time to keep memory bounded at 4K.
          Data := Copy(Input[I]);
          if DynamicMode='long' then
          begin
            Left := ((I mod 60)*Integer(W)) div 90;
            for Row := Integer(H) div 3 to (Integer(H)*2 div 3)-1 do
              FillChar(Data[Row*W+Left],W div 3,48+(Row mod 16)*10);
          end
          else
          for Y := 0 to Integer(H)-1 do
            for X := 0 to Integer(W)-1 do
              Data[Y*W+X] := 32 + ((X+((I mod 60)*13)) xor (Y*3)) mod 192;
          S := Sample(Data,I);
        end
        else S := Sample(Input[I],I);
        HR := T.ProcessInput(0,S,0); S := nil;
        if not IsMediaFoundationResult(HR,MF_E_NOTACCEPTING_VALUE) then
        begin Check(HR,'ProcessInput'); Inc(I); if Async<>0 then Dec(Credits); end;
      end;
      if (I=Length(Input)) and not Ended then
      begin
        Check(T.ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM,0),'end stream');
        Check(T.ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN,0),'drain'); Ended := True;
        if Async=0 then begin Pump; Drained := True; end;
      end;
      if Ended and Drained then Break;
    end;
    Report.Add('elapsed_ms',Int64(GetTickCount64-Started));
    Report.Add('submitted_samples',I); Report.Add('output_bytes',TotalBytes);
    Report.Add('output_packets',Length(Output)); Report.Add('decoded_frames',Decoded);
    Report.Add('drained',Drained);
    if not Drained then raise Exception.Create('Streaming did not drain before the probe deadline');
    if Encode then
    begin
      if Length(Output)=0 then raise Exception.Create('No encoded samples');
      Check(T.GetOutputCurrentType(0,MT),'final output type');
      Async := 0;
      if (MT.GetBlobSize(SequenceHeader,Async)>=0) and (Async>0) and (Async<1048576) then
      begin SetLength(Header,Async); Check(MT.GetBlob(SequenceHeader,@Header[0],Async,Async),'sequence header'); end;
      if DynamicMode='' then SaveFixture(Path,W,H,Header,Output)
      else
      begin
        PacketSizes := TJSONArray.Create; Report.Add('packet_bytes_in_output_order',PacketSizes);
        for X := 0 to High(Output) do PacketSizes.Add(Length(Output[X]));
        Report.Add('average_output_bps',TotalBytes*8*30 div FrameCount);
        if DynamicMode='long' then
        begin
          Report.Add('unassigned_timestamp_packets',UnassignedPackets);
          for Phase := 0 to 2 do
          begin
            PhaseReport := TJSONObject.Create; Report.Add('phase_'+IntToStr(Phase),PhaseReport);
            PhaseReport.Add('packets',PhasePackets[Phase]);
            PhaseReport.Add('bytes',PhaseBytes[Phase]);
            PhaseReport.Add('average_bps',PhaseBytes[Phase]*8 div 10);
            PhaseReport.Add('settled_bps_excluding_first_2_seconds',SettledBytes[Phase]*8 div 8);
          end;
        end;
        if DynamicMode='long' then
          Report.Add('phase_attribution','Output sample timestamps; 10-second phases, settled window excludes first 2 seconds')
        else Report.Add('phase_attribution','Output order only; delayed packets are not attributed to input phases');
        if Length(Output)<>FrameCount then raise Exception.Create('Dynamic output packet count mismatch');
      end;
      Report.Add('encoded_output_produced',True);
      Report.Add('stream_validity','Requires independent decoder test');
    end
    else
    begin
      if DecodeStream then
      begin
        if Decoded<>Length(Input) then raise Exception.Create('Decoded stream frame count mismatch');
        Report.Add('stream_frame_count_verified',True);
        Report.Add('synthetic_pattern_verified',False);
      end
      else
      begin
        if Decoded<>Frames then raise Exception.CreateFmt('Expected %d decoded frames, got %d',[Frames,Decoded]);
        Report.Add('synthetic_pattern_verified',True);
      end;
    end;
    Report.Add('success',True);
  finally
    if Assigned(T) then begin T.ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH,0); T.ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING,0); end;
    S := nil; MT := nil; Ev := nil; Gen := nil; Attr := nil; T := nil;
    if Assigned(A) then A.ShutdownObject;
  end;
end;

var StartedCOM, StartedMF: Boolean; ExitStatus: Integer;
begin
  SetTextCodePage(Output,CP_UTF8);
  Report := TJSONObject.Create; ExitStatus := 0; StartedCOM := False; StartedMF := False;
  try
    Report.Add('tool','LetsAssist codec probe 5');
{$IFDEF HEVC_PROBE_H264_SELFTEST}
    Report.Add('codec','H264');
    Report.Add('selftest','H.264 harness test only; not evidence of HEVC support');
{$ELSE}
    Report.Add('codec','HEVC');
{$ENDIF}
    try
      Check(CoInitializeEx(nil,COINIT_MULTITHREADED),'COM startup'); StartedCOM := True;
      Check(MFStartup(MF_VERSION,MFSTARTUP_FULL),'MF startup'); StartedMF := True;
      if ParamStr(1)='inventory' then
      begin Report.Add('encoders',Enumerate(True)); Report.Add('decoders',Enumerate(False)); end
      else if (ParamStr(1)='decode-stream') and (ParamCount=5) then
      begin
        DecodeStream := True;
        Probe(False,StrToInt(ParamStr(2)),0,0,ParamStr(5));
      end
      else if ((ParamStr(1)='encode') or (ParamStr(1)='decode')) and (ParamCount=5) then
        Probe(ParamStr(1)='encode',StrToInt(ParamStr(2)),StrToInt(ParamStr(3)),StrToInt(ParamStr(4)),ParamStr(5))
      else if (ParamStr(1)='dynamic') and (ParamCount=5) then
      begin
        DynamicMode := ParamStr(5);
        if (DynamicMode<>'default') and (DynamicMode<>'initial') and
          (DynamicMode<>'cbr') and (DynamicMode<>'cbr-before') and (DynamicMode<>'long') then
          raise Exception.Create('Dynamic mode must be default, initial, cbr or cbr-before');
        Probe(True,StrToInt(ParamStr(2)),StrToInt(ParamStr(3)),StrToInt(ParamStr(4)),'');
      end
      else raise Exception.Create('Usage: HevcProbe inventory | encode/decode INDEX WIDTH HEIGHT FIXTURE | dynamic INDEX WIDTH HEIGHT default/initial/cbr/cbr-before');
    except on E: Exception do begin Report.Add('error',E.Message); ExitStatus := 1; end; end;
    if StartedMF then MFShutdown;
    if StartedCOM then CoUninitialize;
    WriteLn(Report.FormatJSON);
  finally Report.Free; end;
  Halt(ExitStatus);
end.
