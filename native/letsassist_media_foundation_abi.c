#define COBJMACROS
#include <stddef.h>
#include <stdio.h>
#include <windows.h>
#include <initguid.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mftransform.h>
#include <wmcodecdsp.h>
#include <codecapi.h>

#define SLOT(type, member) (offsetof(type, member) / sizeof(void *))

static const GUID kCodecApiLowLatencyMode = {
    STATIC_CODECAPI_AVLowLatencyMode
};
static const GUID kCodecApiRealTime = {
    STATIC_CODECAPI_AVEncCommonRealTime
};
static const GUID kCodecApiBPictureCount = {
    STATIC_CODECAPI_AVEncMPVDefaultBPictureCount
};

static void print_guid(const char *name, const GUID *value) {
    printf("%s={%08lX-%04X-%04X-%02X%02X-%02X%02X%02X%02X%02X%02X}\n",
        name, (unsigned long)value->Data1, value->Data2, value->Data3,
        value->Data4[0], value->Data4[1], value->Data4[2], value->Data4[3],
        value->Data4[4], value->Data4[5], value->Data4[6], value->Data4[7]);
}

_Static_assert(sizeof(MFT_INPUT_STREAM_INFO) == 24,
    "MFT_INPUT_STREAM_INFO size changed");
_Static_assert(sizeof(MFT_OUTPUT_STREAM_INFO) == 12,
    "MFT_OUTPUT_STREAM_INFO size changed");
_Static_assert(sizeof(MFT_OUTPUT_DATA_BUFFER) == 32,
    "MFT_OUTPUT_DATA_BUFFER size changed");
_Static_assert(SLOT(IMFTransformVtbl, SetInputType) == 15,
    "IMFTransform SetInputType slot changed");
_Static_assert(SLOT(IMFTransformVtbl, SetOutputType) == 16,
    "IMFTransform SetOutputType slot changed");
_Static_assert(SLOT(IMFTransformVtbl, ProcessMessage) == 23,
    "IMFTransform ProcessMessage slot changed");
_Static_assert(SLOT(IMFTransformVtbl, ProcessInput) == 24,
    "IMFTransform ProcessInput slot changed");
_Static_assert(SLOT(IMFTransformVtbl, ProcessOutput) == 25,
    "IMFTransform ProcessOutput slot changed");
_Static_assert(SLOT(IMFAttributesVtbl, SetGUID) == 24,
    "IMFAttributes SetGUID slot changed");
_Static_assert(SLOT(IMFAttributesVtbl, SetUINT32) == 21,
    "IMFAttributes SetUINT32 slot changed");
_Static_assert(SLOT(IMFAttributesVtbl, SetUINT64) == 22,
    "IMFAttributes SetUINT64 slot changed");
_Static_assert(SLOT(IMFMediaBufferVtbl, Lock) == 3,
    "IMFMediaBuffer Lock slot changed");
_Static_assert(SLOT(IMFSampleVtbl, SetSampleTime) == 36,
    "IMFSample SetSampleTime slot changed");
_Static_assert(SLOT(IMFSampleVtbl, AddBuffer) == 42,
    "IMFSample AddBuffer slot changed");
_Static_assert(SLOT(IMFActivateVtbl, ActivateObject) == 33,
    "IMFActivate ActivateObject slot changed");
_Static_assert(SLOT(IMFActivateVtbl, ShutdownObject) == 34,
    "IMFActivate ShutdownObject slot changed");
_Static_assert(SLOT(IMFMediaEventVtbl, GetType) == 33,
    "IMFMediaEvent GetType slot changed");
_Static_assert(SLOT(IMFMediaEventGeneratorVtbl, GetEvent) == 3,
    "IMFMediaEventGenerator GetEvent slot changed");
_Static_assert(SLOT(IMFMediaEventGeneratorVtbl, BeginGetEvent) == 4,
    "IMFMediaEventGenerator BeginGetEvent slot changed");
_Static_assert(SLOT(IMFMediaEventGeneratorVtbl, EndGetEvent) == 5,
    "IMFMediaEventGenerator EndGetEvent slot changed");
_Static_assert(SLOT(IMFMediaEventGeneratorVtbl, QueueEvent) == 6,
    "IMFMediaEventGenerator QueueEvent slot changed");
_Static_assert(SLOT(ICodecAPIVtbl, IsSupported) == 3,
    "ICodecAPI IsSupported slot changed");
_Static_assert(SLOT(ICodecAPIVtbl, GetValue) == 8,
    "ICodecAPI GetValue slot changed");
_Static_assert(SLOT(ICodecAPIVtbl, SetValue) == 9,
    "ICodecAPI SetValue slot changed");
_Static_assert(MF_EVENT_FLAG_NO_WAIT == 1,
    "MF_EVENT_FLAG_NO_WAIT value changed");
_Static_assert(METransformNeedInput == 601 && METransformHaveOutput == 602 &&
    METransformDrainComplete == 603,
    "Asynchronous transform event values changed");

int main(void) {
    HRESULT status;
    IMFTransform *decoder = NULL;
    IMFTransform *transform = NULL;

    status = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(status) && status != RPC_E_CHANGED_MODE) {
        fprintf(stderr, "CoInitializeEx failed: 0x%08lX\n", (unsigned long)status);
        return 1;
    }
    status = MFStartup(MF_VERSION, MFSTARTUP_FULL);
    if (FAILED(status)) {
        fprintf(stderr, "MFStartup failed: 0x%08lX\n", (unsigned long)status);
        CoUninitialize();
        return 1;
    }
    status = CoCreateInstance(&CLSID_CMSH264DecoderMFT, NULL,
        CLSCTX_INPROC_SERVER, &IID_IMFTransform, (void **)&decoder);
    if (FAILED(status)) {
        fprintf(stderr, "H.264 decoder activation failed: 0x%08lX\n",
            (unsigned long)status);
        IMFTransform_Release(transform);
        MFShutdown();
        CoUninitialize();
        return 1;
    }
    status = CoCreateInstance(&CLSID_CMSH264EncoderMFT, NULL,
        CLSCTX_INPROC_SERVER, &IID_IMFTransform, (void **)&transform);
    if (FAILED(status)) {
        fprintf(stderr, "H.264 encoder activation failed: 0x%08lX\n",
            (unsigned long)status);
        MFShutdown();
        CoUninitialize();
        return 1;
    }

    printf("LetsAssist Media Foundation C ABI/runtime checks: OK\n");
    printf("IMFTransform slots: SetInputType=%zu SetOutputType=%zu "
           "ProcessMessage=%zu ProcessInput=%zu ProcessOutput=%zu\n",
        SLOT(IMFTransformVtbl, SetInputType),
        SLOT(IMFTransformVtbl, SetOutputType),
        SLOT(IMFTransformVtbl, ProcessMessage),
        SLOT(IMFTransformVtbl, ProcessInput),
        SLOT(IMFTransformVtbl, ProcessOutput));
    printf("IMFActivate slots: ActivateObject=%zu ShutdownObject=%zu\n",
        SLOT(IMFActivateVtbl, ActivateObject),
        SLOT(IMFActivateVtbl, ShutdownObject));
    printf("IMFMediaEventGenerator slots: GetEvent=%zu BeginGetEvent=%zu "
           "EndGetEvent=%zu QueueEvent=%zu\n",
        SLOT(IMFMediaEventGeneratorVtbl, GetEvent),
        SLOT(IMFMediaEventGeneratorVtbl, BeginGetEvent),
        SLOT(IMFMediaEventGeneratorVtbl, EndGetEvent),
        SLOT(IMFMediaEventGeneratorVtbl, QueueEvent));
    printf("ICodecAPI slots: IsSupported=%zu GetValue=%zu SetValue=%zu\n",
        SLOT(ICodecAPIVtbl, IsSupported), SLOT(ICodecAPIVtbl, GetValue),
        SLOT(ICodecAPIVtbl, SetValue));
    print_guid("CLSID_CMSH264EncoderMFT", &CLSID_CMSH264EncoderMFT);
    print_guid("CLSID_CMSH264DecoderMFT", &CLSID_CMSH264DecoderMFT);
    print_guid("MFMediaType_Video", &MFMediaType_Video);
    print_guid("MFVideoFormat_NV12", &MFVideoFormat_NV12);
    print_guid("MFVideoFormat_H264", &MFVideoFormat_H264);
    print_guid("MF_MT_MAJOR_TYPE", &MF_MT_MAJOR_TYPE);
    print_guid("MF_MT_SUBTYPE", &MF_MT_SUBTYPE);
    print_guid("MF_MT_AVG_BITRATE", &MF_MT_AVG_BITRATE);
    print_guid("MF_MT_INTERLACE_MODE", &MF_MT_INTERLACE_MODE);
    print_guid("MF_MT_FRAME_SIZE", &MF_MT_FRAME_SIZE);
    print_guid("MF_MT_FRAME_RATE", &MF_MT_FRAME_RATE);
    print_guid("MF_MT_PIXEL_ASPECT_RATIO", &MF_MT_PIXEL_ASPECT_RATIO);
    print_guid("MF_MT_DEFAULT_STRIDE", &MF_MT_DEFAULT_STRIDE);
    print_guid("MFSampleExtension_CleanPoint", &MFSampleExtension_CleanPoint);
    print_guid("MF_LOW_LATENCY", &MF_LOW_LATENCY);
    print_guid("CODECAPI_AVLowLatencyMode", &kCodecApiLowLatencyMode);
    print_guid("CODECAPI_AVEncCommonRealTime", &kCodecApiRealTime);
    print_guid("CODECAPI_AVEncMPVDefaultBPictureCount",
        &kCodecApiBPictureCount);

    IMFTransform_Release(decoder);
    IMFTransform_Release(transform);
    MFShutdown();
    CoUninitialize();
    return 0;
}
