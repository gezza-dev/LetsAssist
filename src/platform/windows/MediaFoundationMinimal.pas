unit MediaFoundationMinimal;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  ActiveX,
  Windows;

type
  TMftRegisterTypeInfo = record
    MajorType: TGUID;
    Subtype: TGUID;
  end;

  IMFAttributes = interface(IUnknown)
    ['{2CD2D921-C447-44A7-A13C-4ADABFC247E3}']
    function GetItem(constref AKey: TGUID; AValue: Pointer): HRESULT; stdcall;
    function GetItemType(constref AKey: TGUID; out AType: DWORD): HRESULT; stdcall;
    function CompareItem(constref AKey: TGUID; AValue: Pointer;
      out AResult: LongBool): HRESULT; stdcall;
    function Compare(AOther: Pointer; AMatchType: DWORD;
      out AResult: LongBool): HRESULT; stdcall;
    function GetUINT32(constref AKey: TGUID; out AValue: DWORD): HRESULT; stdcall;
    function GetUINT64(constref AKey: TGUID; out AValue: QWord): HRESULT; stdcall;
    function GetDouble(constref AKey: TGUID; out AValue: Double): HRESULT; stdcall;
    function GetGUID(constref AKey: TGUID; out AValue: TGUID): HRESULT; stdcall;
    function GetStringLength(constref AKey: TGUID; out ALength: DWORD): HRESULT; stdcall;
    function GetString(constref AKey: TGUID; AValue: PWideChar;
      ABufferSize: DWORD; out ALength: DWORD): HRESULT; stdcall;
    function GetAllocatedString(constref AKey: TGUID; out AValue: PWideChar;
      out ALength: DWORD): HRESULT; stdcall;
    function GetBlobSize(constref AKey: TGUID; out ASize: DWORD): HRESULT; stdcall;
    function GetBlob(constref AKey: TGUID; ABuffer: PByte; ABufferSize: DWORD;
      out ABlobSize: DWORD): HRESULT; stdcall;
    function GetAllocatedBlob(constref AKey: TGUID; out ABuffer: PByte;
      out ASize: DWORD): HRESULT; stdcall;
    function GetUnknown(constref AKey, AIID: TGUID;
      out AObject): HRESULT; stdcall;
    function SetItem(constref AKey: TGUID; AValue: Pointer): HRESULT; stdcall;
    function DeleteItem(constref AKey: TGUID): HRESULT; stdcall;
    function DeleteAllItems: HRESULT; stdcall;
    function SetUINT32(constref AKey: TGUID; AValue: DWORD): HRESULT; stdcall;
    function SetUINT64(constref AKey: TGUID; AValue: QWord): HRESULT; stdcall;
    function SetDouble(constref AKey: TGUID; AValue: Double): HRESULT; stdcall;
    function SetGUID(constref AKey, AValue: TGUID): HRESULT; stdcall;
    function SetString(constref AKey: TGUID; AValue: PWideChar): HRESULT; stdcall;
    function SetBlob(constref AKey: TGUID; ABuffer: PByte;
      ABufferSize: DWORD): HRESULT; stdcall;
    function SetUnknown(constref AKey: TGUID; AObject: IUnknown): HRESULT; stdcall;
    function LockStore: HRESULT; stdcall;
    function UnlockStore: HRESULT; stdcall;
    function GetCount(out AItems: DWORD): HRESULT; stdcall;
    function GetItemByIndex(AIndex: DWORD; out AKey: TGUID;
      AValue: Pointer): HRESULT; stdcall;
    function CopyAllItems(ADestination: IMFAttributes): HRESULT; stdcall;
  end;

  IMFMediaType = interface(IMFAttributes)
    ['{44AE0FA8-EA31-4109-8D2E-4CAE4997C555}']
    function GetMajorType(out AMajorType: TGUID): HRESULT; stdcall;
    function IsCompressedFormat(out ACompressed: LongBool): HRESULT; stdcall;
    function IsEqual(AOther: IMFMediaType; out AFlags: DWORD): HRESULT; stdcall;
    function GetRepresentation(constref ARepresentation: TGUID;
      out AValue: Pointer): HRESULT; stdcall;
    function FreeRepresentation(constref ARepresentation: TGUID;
      AValue: Pointer): HRESULT; stdcall;
  end;

  IMFMediaBuffer = interface(IUnknown)
    ['{045FA593-8799-42B8-BC8D-8968C6453507}']
    function Lock(out ABuffer: PByte; AMaximumLength,
      ACurrentLength: PDWORD): HRESULT; stdcall;
    function Unlock: HRESULT; stdcall;
    function GetCurrentLength(out ACurrentLength: DWORD): HRESULT; stdcall;
    function SetCurrentLength(ACurrentLength: DWORD): HRESULT; stdcall;
    function GetMaxLength(out AMaximumLength: DWORD): HRESULT; stdcall;
  end;

  IMFDXGIBuffer = interface(IUnknown)
    ['{E7174CFA-1C9E-48B1-8866-626226BFC258}']
    function GetResource(constref AIID: TGUID; out AResource): HRESULT; stdcall;
    function GetSubresourceIndex(out ASubresourceIndex: DWORD): HRESULT; stdcall;
    function GetUnknown(constref AKey, AIID: TGUID;
      out AObject): HRESULT; stdcall;
    function SetUnknown(constref AKey: TGUID; AObject: IUnknown): HRESULT; stdcall;
  end;

  IMFSample = interface(IMFAttributes)
    ['{C40A00F2-B93A-4D80-AE8C-5A1C634F58E4}']
    function GetSampleFlags(out AFlags: DWORD): HRESULT; stdcall;
    function SetSampleFlags(AFlags: DWORD): HRESULT; stdcall;
    function GetSampleTime(out ASampleTime: Int64): HRESULT; stdcall;
    function SetSampleTime(ASampleTime: Int64): HRESULT; stdcall;
    function GetSampleDuration(out ASampleDuration: Int64): HRESULT; stdcall;
    function SetSampleDuration(ASampleDuration: Int64): HRESULT; stdcall;
    function GetBufferCount(out ABufferCount: DWORD): HRESULT; stdcall;
    function GetBufferByIndex(AIndex: DWORD;
      out ABuffer: IMFMediaBuffer): HRESULT; stdcall;
    function ConvertToContiguousBuffer(out ABuffer: IMFMediaBuffer): HRESULT; stdcall;
    function AddBuffer(ABuffer: IMFMediaBuffer): HRESULT; stdcall;
    function RemoveBufferByIndex(AIndex: DWORD): HRESULT; stdcall;
    function RemoveAllBuffers: HRESULT; stdcall;
    function GetTotalLength(out ATotalLength: DWORD): HRESULT; stdcall;
    function CopyToBuffer(ABuffer: IMFMediaBuffer): HRESULT; stdcall;
  end;

  TMftInputStreamInfo = record
    MaxLatency100Nanoseconds: Int64;
    Flags: DWORD;
    Size: DWORD;
    MaxLookahead: DWORD;
    Alignment: DWORD;
  end;

  TMftOutputStreamInfo = record
    Flags: DWORD;
    Size: DWORD;
    Alignment: DWORD;
  end;

  TMftOutputDataBuffer = record
    StreamID: DWORD;
    Sample: Pointer;
    Status: DWORD;
    Events: Pointer;
  end;

  IMFTransform = interface(IUnknown)
    ['{BF94C121-5B05-4E6F-8000-BA598961414D}']
    function GetStreamLimits(out AInputMinimum, AInputMaximum,
      AOutputMinimum, AOutputMaximum: DWORD): HRESULT; stdcall;
    function GetStreamCount(out AInputStreams,
      AOutputStreams: DWORD): HRESULT; stdcall;
    function GetStreamIDs(AInputArraySize: DWORD; AInputIDs: PDWORD;
      AOutputArraySize: DWORD; AOutputIDs: PDWORD): HRESULT; stdcall;
    function GetInputStreamInfo(AStreamID: DWORD;
      out AInfo: TMftInputStreamInfo): HRESULT; stdcall;
    function GetOutputStreamInfo(AStreamID: DWORD;
      out AInfo: TMftOutputStreamInfo): HRESULT; stdcall;
    function GetAttributes(out AAttributes: IMFAttributes): HRESULT; stdcall;
    function GetInputStreamAttributes(AStreamID: DWORD;
      out AAttributes: IMFAttributes): HRESULT; stdcall;
    function GetOutputStreamAttributes(AStreamID: DWORD;
      out AAttributes: IMFAttributes): HRESULT; stdcall;
    function DeleteInputStream(AStreamID: DWORD): HRESULT; stdcall;
    function AddInputStreams(AStreamCount: DWORD; AStreamIDs: PDWORD): HRESULT; stdcall;
    function GetInputAvailableType(AStreamID, ATypeIndex: DWORD;
      out AMediaType: IMFMediaType): HRESULT; stdcall;
    function GetOutputAvailableType(AStreamID, ATypeIndex: DWORD;
      out AMediaType: IMFMediaType): HRESULT; stdcall;
    function SetInputType(AStreamID: DWORD; AMediaType: IMFMediaType;
      AFlags: DWORD): HRESULT; stdcall;
    function SetOutputType(AStreamID: DWORD; AMediaType: IMFMediaType;
      AFlags: DWORD): HRESULT; stdcall;
    function GetInputCurrentType(AStreamID: DWORD;
      out AMediaType: IMFMediaType): HRESULT; stdcall;
    function GetOutputCurrentType(AStreamID: DWORD;
      out AMediaType: IMFMediaType): HRESULT; stdcall;
    function GetInputStatus(AStreamID: DWORD; out AFlags: DWORD): HRESULT; stdcall;
    function GetOutputStatus(out AFlags: DWORD): HRESULT; stdcall;
    function SetOutputBounds(ALowerBound, AUpperBound: Int64): HRESULT; stdcall;
    function ProcessEvent(AInputStreamID: DWORD; AEvent: Pointer): HRESULT; stdcall;
    function ProcessMessage(AMessage: DWORD; AParameter: PtrUInt): HRESULT; stdcall;
    function ProcessInput(AInputStreamID: DWORD; ASample: IMFSample;
      AFlags: DWORD): HRESULT; stdcall;
    function ProcessOutput(AFlags, AOutputBufferCount: DWORD;
      var AOutputSamples: TMftOutputDataBuffer;
      out AStatus: DWORD): HRESULT; stdcall;
  end;

  IMFActivate = interface(IMFAttributes)
    ['{7FEE9E9A-4A89-47A6-899C-B6A53A70FB67}']
    function ActivateObject(constref AIID: TGUID; out AObject): HRESULT; stdcall;
    function ShutdownObject: HRESULT; stdcall;
    function DetachObject: HRESULT; stdcall;
  end;

  IMFMediaEvent = interface(IMFAttributes)
    ['{DF598932-F10C-4E39-BBA2-C308F101DAA3}']
    function GetType(out AType: DWORD): HRESULT; stdcall;
    function GetExtendedType(out AExtendedType: TGUID): HRESULT; stdcall;
    function GetStatus(out AStatus: HRESULT): HRESULT; stdcall;
    function GetValue(AValue: Pointer): HRESULT; stdcall;
  end;

  IMFMediaEventGenerator = interface(IUnknown)
    ['{2CD0BD52-BCD5-4B89-B62C-EADC0C031E7D}']
    function GetEvent(AFlags: DWORD; out AEvent: IMFMediaEvent): HRESULT; stdcall;
    function BeginGetEvent(ACallback: Pointer; AState: IUnknown): HRESULT; stdcall;
    function EndGetEvent(AResult: Pointer; out AEvent: IMFMediaEvent): HRESULT; stdcall;
    function QueueEvent(AType: DWORD; constref AExtendedType: TGUID;
      AStatus: HRESULT; AValue: Pointer): HRESULT; stdcall;
  end;

  IMFDXGIDeviceManager = interface(IUnknown)
    ['{EB533D5D-2DB6-40F8-97A9-494692014F07}']
    function CloseDeviceHandle(ADevice: THandle): HRESULT; stdcall;
    function GetVideoService(ADevice: THandle; constref AIID: TGUID;
      out AService): HRESULT; stdcall;
    function LockDevice(ADevice: THandle; constref AIID: TGUID;
      out ADeviceObject; ABlock: LongBool): HRESULT; stdcall;
    function OpenDeviceHandle(out ADevice: THandle): HRESULT; stdcall;
    function ResetDevice(ADevice: IUnknown; AResetToken: DWORD): HRESULT; stdcall;
    function TestDevice(ADevice: THandle): HRESULT; stdcall;
    function UnlockDevice(ADevice: THandle; ASaveState: LongBool): HRESULT; stdcall;
  end;

const
  MF_VERSION = $00020070;
  MFSTARTUP_FULL = 0;

  MFT_OUTPUT_STREAM_PROVIDES_SAMPLES = $00000100;
  MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES = $00000200;

  MFT_ENUM_FLAG_HARDWARE = $00000004;
  MFT_ENUM_FLAG_SORTANDFILTER = $00000040;

  MFT_MESSAGE_COMMAND_FLUSH = 0;
  MFT_MESSAGE_COMMAND_DRAIN = 1;
  MFT_MESSAGE_SET_D3D_MANAGER = 2;
  MFT_MESSAGE_NOTIFY_BEGIN_STREAMING = $10000000;
  MFT_MESSAGE_NOTIFY_END_STREAMING = $10000001;
  MFT_MESSAGE_NOTIFY_END_OF_STREAM = $10000002;
  MFT_MESSAGE_NOTIFY_START_OF_STREAM = $10000003;

  MF_EVENT_FLAG_NO_WAIT = $00000001;
  ME_TRANSFORM_UNKNOWN = 600;
  ME_TRANSFORM_NEED_INPUT = 601;
  ME_TRANSFORM_HAVE_OUTPUT = 602;
  ME_TRANSFORM_DRAIN_COMPLETE = 603;
  ME_TRANSFORM_MARKER = 604;

  MF_E_NOTACCEPTING_VALUE = $C00D36B5;
  MF_E_NO_EVENTS_AVAILABLE_VALUE = $C00D3E80;
  MF_E_TRANSFORM_STREAM_CHANGE_VALUE = $C00D6D61;
  MF_E_TRANSFORM_NEED_MORE_INPUT_VALUE = $C00D6D72;

  CLSID_CMSH264DecoderMFT: TGUID = '{62CE7E72-4C71-4D20-B15D-452831A87D9D}';
  CLSID_CMSH264EncoderMFT: TGUID = '{6CA50344-051A-4DED-9779-A43305165E35}';
  MFT_CATEGORY_VIDEO_ENCODER: TGUID = '{F79EAC7D-E545-4387-BDEE-D647D7BDE42A}';
  MFMediaType_Video: TGUID = '{73646976-0000-0010-8000-00AA00389B71}';
  MFVideoFormat_NV12: TGUID = '{3231564E-0000-0010-8000-00AA00389B71}';
  MFVideoFormat_H264: TGUID = '{34363248-0000-0010-8000-00AA00389B71}';
  MF_MT_MAJOR_TYPE: TGUID = '{48EBA18E-F8C9-4687-BF11-0A74C9F96A8F}';
  MF_MT_SUBTYPE: TGUID = '{F7E34C9A-42E8-4714-B74B-CB29D72C35E5}';
  MF_MT_AVG_BITRATE: TGUID = '{20332624-FB0D-4D9E-BD0D-CBF6786C102E}';
  MF_MT_INTERLACE_MODE: TGUID = '{E2724BB8-E676-4806-B4B2-A8D6EFB44CCD}';
  MF_MT_FRAME_SIZE: TGUID = '{1652C33D-D6B2-4012-B834-72030849A37D}';
  MF_MT_FRAME_RATE: TGUID = '{C459A2E8-3D2C-4E44-B132-FEE5156C7BB0}';
  MF_MT_PIXEL_ASPECT_RATIO: TGUID = '{C6376A1E-8D0A-4027-BE45-6D9A0AD39BB6}';
  MF_MT_DEFAULT_STRIDE: TGUID = '{644B4E48-1E02-4516-B0EB-C01CA9D49AC6}';
  MFSampleExtension_CleanPoint: TGUID = '{9CDF01D8-A0F0-43BA-B077-EAA06CBD728A}';
  MF_LOW_LATENCY: TGUID = '{9C27891A-ED7A-40E1-88E8-B22727A024EE}';
  MF_TRANSFORM_ASYNC: TGUID = '{F81A699A-649A-497D-8C73-29F8FED6AD7A}';
  MF_TRANSFORM_ASYNC_UNLOCK: TGUID = '{E5666D6B-3422-4EB6-A421-DA7DB1F8E207}';

function MFStartup(AVersion: ULONG; AFlags: DWORD): HRESULT; stdcall;
  external 'mfplat.dll';
function MFShutdown: HRESULT; stdcall; external 'mfplat.dll';
function MFCreateMediaType(out AMediaType: IMFMediaType): HRESULT; stdcall;
  external 'mfplat.dll';
function MFCreateMemoryBuffer(AMaximumLength: DWORD;
  out ABuffer: IMFMediaBuffer): HRESULT; stdcall; external 'mfplat.dll';
function MFCreateSample(out ASample: IMFSample): HRESULT; stdcall;
  external 'mfplat.dll';
function MFCreateDXGISurfaceBuffer(constref AIID: TGUID; ASurface: IUnknown;
  ASubresourceIndex: DWORD; ABottomUpWhenLinear: LongBool;
  out ABuffer: IMFMediaBuffer): HRESULT; stdcall; external 'mfplat.dll';
function MFCreateDXGIDeviceManager(out AResetToken: DWORD;
  out AManager: IMFDXGIDeviceManager): HRESULT; stdcall; external 'mfplat.dll';
function MFTEnumEx(ACategory: TGUID; AFlags: DWORD;
  AInputType, AOutputType: Pointer; out AActivateArray: Pointer;
  out AActivateCount: DWORD): HRESULT; stdcall; external 'mfplat.dll';

function IsMediaFoundationResult(AResult: HRESULT; AValue: Cardinal): Boolean;
function PackRatio(ANumerator, ADenominator: Cardinal): QWord;

implementation

function IsMediaFoundationResult(AResult: HRESULT; AValue: Cardinal): Boolean;
begin
  Result := Cardinal(AResult) = AValue;
end;

function PackRatio(ANumerator, ADenominator: Cardinal): QWord;
begin
  Result := (QWord(ANumerator) shl 32) or QWord(ADenominator);
end;

end.
