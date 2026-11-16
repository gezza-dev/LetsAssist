#include <windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mftransform.h>
#include <codecapi.h>
#include <wmcodecdsp.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <deque>
#include <memory>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace {

constexpr GUID LowLatency = {0x9c27891a, 0xed7a, 0x40e1, {0x88, 0xe8, 0xb2, 0x27, 0x27, 0xa0, 0x24, 0xee}};
constexpr DWORD MaxFrameBytes = 8 * 1024 * 1024;

uint32_t annexBTypes(const std::vector<BYTE>& bytes) {
    uint32_t flags = 0;
    for (size_t i = 2; i + 1 < bytes.size(); ++i) {
        if (bytes[i] == 1 && bytes[i - 1] == 0 && bytes[i - 2] == 0)
            flags |= 1u << (bytes[i + 1] & 31);
    }
    return flags;
}

struct Output {
    std::vector<BYTE> bytes;
    int64_t timestamp = 0;
    uint32_t key = 0;
};

struct Codec {
    bool encoder = false;
    bool comStarted = false;
    bool mfStarted = false;
    UINT32 width = 0;
    UINT32 height = 0;
    UINT32 outputStride = 0;
    UINT32 outputHeight = 0;
    LONGLONG duration = 0;
    ComPtr<IMFTransform> transform;
    ComPtr<ICodecAPI> properties;
    std::deque<Output> pending;
    Output delivered;

    ~Codec() {
        if (transform) transform->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
        properties.Reset();
        transform.Reset();
        if (mfStarted) MFShutdown();
        if (comStarted) CoUninitialize();
    }

    HRESULT setProperty(const GUID& property, VARTYPE type, ULONG value) {
        if (!properties) return E_NOINTERFACE;
        VARIANT setting{};
        setting.vt = type;
        if (type == VT_BOOL) setting.boolVal = value ? VARIANT_TRUE : VARIANT_FALSE;
        else setting.ulVal = value;
        return properties->SetValue(&property, &setting);
    }

    HRESULT negotiateNV12() {
        for (DWORD i = 0; ; ++i) {
            ComPtr<IMFMediaType> type;
            HRESULT hr = transform->GetOutputAvailableType(0, i, &type);
            if (FAILED(hr)) return hr;
            GUID format{};
            if (FAILED(type->GetGUID(MF_MT_SUBTYPE, &format)) || format != MFVideoFormat_NV12) continue;

            UINT32 storageWidth = 0, storageHeight = 0, stride = 0;
            hr = MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &storageWidth, &storageHeight);
            if (FAILED(hr)) return hr;
            if (FAILED(type->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride))) stride = storageWidth;
            if (storageWidth < width || storageHeight < height || stride < storageWidth ||
                storageWidth > width + 64 || storageHeight > height + 64 || stride > storageWidth + 256) return MF_E_INVALIDMEDIATYPE;
            hr = transform->SetOutputType(0, type.Get(), 0);
            if (FAILED(hr)) return hr;
            outputStride = stride;
            outputHeight = storageHeight;
            return S_OK;
        }
    }

    HRESULT initialize(bool encode, UINT32 w, UINT32 h, UINT32 fps, UINT32 bitrate);
    HRESULT pull();
    HRESULT addParameterSets(Output& output);
};

HRESULT videoType(ComPtr<IMFMediaType>& type, const GUID& subtype, UINT32 w, UINT32 h, UINT32 fps) {
    HRESULT hr;
    if (FAILED(hr = MFCreateMediaType(&type)) ||
        FAILED(hr = type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video)) ||
        FAILED(hr = type->SetGUID(MF_MT_SUBTYPE, subtype)) ||
        FAILED(hr = type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive)) ||
        FAILED(hr = MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, w, h)) ||
        FAILED(hr = MFSetAttributeRatio(type.Get(), MF_MT_FRAME_RATE, fps, 1)) ||
        FAILED(hr = MFSetAttributeRatio(type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1))) return hr;
    return S_OK;
}

HRESULT Codec::initialize(bool encode, UINT32 w, UINT32 h, UINT32 fps, UINT32 bitrate) {
    if (w < 2 || h < 2 || w > 8192 || h > 8192 || (w | h) & 1 || fps == 0 || fps > 240)
        return E_INVALIDARG;
    encoder = encode;
    width = w;
    height = h;
    duration = 10000000 / fps;

    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (FAILED(hr)) return hr;
    comStarted = true;
    hr = MFStartup(MF_VERSION, MFSTARTUP_LITE);
    if (FAILED(hr)) return hr;
    mfStarted = true;
    hr = CoCreateInstance(encode ? CLSID_CMSH264EncoderMFT : CLSID_CMSH264DecoderMFT,
                          nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&transform));
    if (FAILED(hr)) return hr;

    transform->QueryInterface(IID_ICodecAPI, reinterpret_cast<void**>(properties.GetAddressOf()));
    ComPtr<IMFAttributes> attrs;
    if (SUCCEEDED(transform->GetAttributes(&attrs))) attrs->SetUINT32(LowLatency, TRUE);
    setProperty(CODECAPI_AVLowLatencyMode, VT_BOOL, TRUE);

    ComPtr<IMFMediaType> h264, nv12;
    if (FAILED(hr = videoType(h264, MFVideoFormat_H264, w, h, fps))) return hr;
    if (encoder) {
        setProperty(CODECAPI_AVEncMPVGOPSize, VT_UI4, 600);
        setProperty(CODECAPI_AVEncMPVDefaultBPictureCount, VT_UI4, 0);
        if (FAILED(hr = h264->SetUINT32(MF_MT_AVG_BITRATE, bitrate)) ||
            FAILED(hr = h264->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_Base)) ||
            FAILED(hr = transform->SetOutputType(0, h264.Get(), 0)) ||
            FAILED(hr = videoType(nv12, MFVideoFormat_NV12, w, h, fps)) ||
            FAILED(hr = nv12->SetUINT32(MF_MT_DEFAULT_STRIDE, w)) ||
            FAILED(hr = transform->SetInputType(0, nv12.Get(), 0))) return hr;
    } else {
        if (FAILED(hr = transform->SetInputType(0, h264.Get(), 0))) return hr;
        if (FAILED(hr = negotiateNV12())) return hr;
    }
    if (FAILED(hr = transform->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0))) return hr;
    return transform->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
}

void bgraToNV12(const BYTE* source, UINT32 stride, BYTE* dest, UINT32 w, UINT32 h) {
    BYTE* chroma = dest + size_t(w) * h;
    for (UINT32 row = 0; row < h; row += 2) {
        auto top = source + size_t(row) * stride;
        auto bottom = top + stride;
        auto y = dest + size_t(row) * w;
        auto uv = chroma + size_t(row / 2) * w;
        for (UINT32 col = 0; col < w; col += 2) {
            int b = 0, g = 0, r = 0;
            for (UINT32 dy = 0; dy < 2; ++dy) {
                for (UINT32 dx = 0; dx < 2; ++dx) {
                    const BYTE* pixel = (dy ? bottom : top) + (col + dx) * 4;
                    y[dy * w + col + dx] = BYTE(((66 * pixel[2] + 129 * pixel[1] + 25 * pixel[0] + 128) >> 8) + 16);
                    b += pixel[0];
                    g += pixel[1];
                    r += pixel[2];
                }
            }
            uv[col] = BYTE(((-38 * r - 74 * g + 112 * b + 512) >> 10) + 128);
            uv[col + 1] = BYTE(((112 * r - 94 * g - 18 * b + 512) >> 10) + 128);
        }
    }
}

HRESULT Codec::addParameterSets(Output& output) {
    constexpr uint32_t parameterSets = (1u << 7) | (1u << 8);
    const uint32_t types = annexBTypes(output.bytes);
    if (types == 0) return MF_E_INVALID_STREAM_DATA;
    if (types & (1u << 5)) output.key = TRUE;
    if (!output.key || (types & parameterSets) == parameterSets) return S_OK;

    ComPtr<IMFMediaType> type;
    HRESULT hr = transform->GetOutputCurrentType(0, &type);
    if (FAILED(hr)) return hr;
    UINT32 length = 0;
    hr = type->GetBlobSize(MF_MT_MPEG_SEQUENCE_HEADER, &length);
    if (FAILED(hr) || length == 0 || length > MaxFrameBytes - output.bytes.size())
        return MF_E_INVALID_STREAM_DATA;
    std::vector<BYTE> header(length);
    hr = type->GetBlob(MF_MT_MPEG_SEQUENCE_HEADER, header.data(), length, nullptr);
    if (FAILED(hr)) return hr;
    if ((annexBTypes(header) & parameterSets) != parameterSets) return MF_E_INVALID_STREAM_DATA;
    header.insert(header.end(), output.bytes.begin(), output.bytes.end());
    output.bytes = std::move(header);
    return S_OK;
}

HRESULT Codec::pull() {
    // A synchronous MFT can report a new NV12 type after parsing the SPS.
    for (unsigned attempt = 0; attempt < 4; ++attempt) {
        HRESULT hr;
        MFT_OUTPUT_STREAM_INFO stream{};
        if (FAILED(hr = transform->GetOutputStreamInfo(0, &stream))) return hr;
        ComPtr<IMFSample> sample;
        if (!(stream.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES)) {
            DWORD size = stream.cbSize;
            if (!encoder) size = std::max<DWORD>(size, outputStride * (outputHeight + outputHeight / 2));
            ComPtr<IMFMediaBuffer> buffer;
            if (FAILED(hr = MFCreateAlignedMemoryBuffer(size, stream.cbAlignment ? stream.cbAlignment - 1 : 0, &buffer)) ||
                FAILED(hr = MFCreateSample(&sample)) ||
                FAILED(hr = sample->AddBuffer(buffer.Get()))) return hr;
        }
        MFT_OUTPUT_DATA_BUFFER data{};
        data.pSample = sample.Get();
        DWORD status = 0;
        hr = transform->ProcessOutput(0, 1, &data, &status);
        if (data.pEvents) data.pEvents->Release();
        if (data.pSample != sample.Get()) sample.Attach(data.pSample);
        if (hr == MF_E_TRANSFORM_STREAM_CHANGE && !encoder) {
            if (FAILED(hr = negotiateNV12())) return hr;
            continue;
        }
        if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) return S_FALSE;
        if (FAILED(hr)) return hr;
        if (!sample) return S_FALSE;

        ComPtr<IMFMediaBuffer> buffer;
        if (FAILED(hr = sample->ConvertToContiguousBuffer(&buffer))) return hr;
        DWORD length = 0;
        if (FAILED(hr = buffer->GetCurrentLength(&length))) return hr;
        if (length == 0) return S_FALSE;
        if (encoder && length > MaxFrameBytes) return MF_E_INVALID_STREAM_DATA;
        if (!encoder && length < outputStride * (outputHeight + outputHeight / 2))
            return MF_E_INVALID_STREAM_DATA;
        if (pending.size() >= 8) return MF_E_NOTACCEPTING;

        Output output;
        output.bytes.resize(encoder ? length : size_t(width) * (height + height / 2));
        BYTE* bytes = nullptr;
        if (FAILED(hr = buffer->Lock(&bytes, nullptr, nullptr))) return hr;
        if (encoder) {
            memcpy(output.bytes.data(), bytes, length);
        } else {
            for (UINT32 row = 0; row < height; ++row)
                memcpy(output.bytes.data() + size_t(row) * width, bytes + size_t(row) * outputStride, width);
            const BYTE* uv = bytes + size_t(outputHeight) * outputStride;
            for (UINT32 row = 0; row < height / 2; ++row)
                memcpy(output.bytes.data() + size_t(height + row) * width, uv + size_t(row) * outputStride, width);
        }
        buffer->Unlock();
        sample->GetSampleTime(&output.timestamp);
        sample->GetUINT32(MFSampleExtension_CleanPoint, &output.key);
        if (encoder && FAILED(hr = addParameterSets(output))) return hr;
        pending.push_back(std::move(output));
        return S_OK;
    }
    return MF_E_INVALIDMEDIATYPE;
}

} // namespace

extern "C" {

__declspec(dllexport) HRESULT la_win_mf_open(UINT32 encoder, UINT32 w, UINT32 h,
                                             UINT32 fps, UINT32 bitrate, Codec** handle) {
    *handle = nullptr;
    auto codec = std::unique_ptr<Codec>(new (std::nothrow) Codec);
    if (!codec) return E_OUTOFMEMORY;
    HRESULT hr = codec->initialize(encoder != 0, w, h, fps, bitrate);
    if (SUCCEEDED(hr)) *handle = codec.release();
    return hr;
}

__declspec(dllexport) void la_win_mf_close(Codec* codec) {
    delete codec;
}

__declspec(dllexport) HRESULT la_win_mf_bitrate(Codec* codec, UINT32 bitrate) {
    return codec->setProperty(CODECAPI_AVEncCommonMeanBitRate, VT_UI4, bitrate);
}

// stride == 0 is packed NV12 for encode or one Annex B access unit for decode.
__declspec(dllexport) HRESULT la_win_mf_submit(Codec* codec, const BYTE* bytes, DWORD length,
                                               UINT32 stride, uint64_t ptsMs, UINT32 key) {
    DWORD size = length;
    if (codec->encoder) {
        size = codec->width * (codec->height + codec->height / 2);
        if (stride) {
            if (stride < codec->width * 4 || uint64_t(stride) * codec->height > length) return E_INVALIDARG;
        } else if (length != size) {
            return E_INVALIDARG;
        }
    } else if (length == 0 || length > MaxFrameBytes) {
        return E_INVALIDARG;
    }
    if (ptsMs > INT64_MAX / 10000) return E_INVALIDARG;

    HRESULT hr;
    ComPtr<IMFMediaBuffer> buffer;
    ComPtr<IMFSample> sample;
    if (FAILED(hr = MFCreateMemoryBuffer(size, &buffer)) ||
        FAILED(hr = MFCreateSample(&sample))) return hr;
    BYTE* target = nullptr;
    if (FAILED(hr = buffer->Lock(&target, nullptr, nullptr))) return hr;
    if (codec->encoder && stride)
        bgraToNV12(bytes, stride, target, codec->width, codec->height);
    else
        memcpy(target, bytes, size);
    buffer->Unlock();

    if (FAILED(hr = buffer->SetCurrentLength(size)) ||
        FAILED(hr = sample->AddBuffer(buffer.Get())) ||
        FAILED(hr = sample->SetSampleTime(LONGLONG(ptsMs * 10000))) ||
        FAILED(hr = sample->SetSampleDuration(codec->duration))) return hr;
    if (key) {
        sample->SetUINT32(MFSampleExtension_CleanPoint, TRUE);
        if (codec->encoder) {
            hr = codec->setProperty(CODECAPI_AVEncVideoForceKeyFrame, VT_UI4, TRUE);
            if (FAILED(hr)) return hr;
        }
    }

    for (unsigned attempt = 0; attempt < 8; ++attempt) {
        hr = codec->transform->ProcessInput(0, sample.Get(), 0);
        if (hr != MF_E_NOTACCEPTING) return hr;
        try {
            hr = codec->pull();
        } catch (const std::bad_alloc&) {
            return E_OUTOFMEMORY;
        }
        if (hr != S_OK) return FAILED(hr) ? hr : MF_E_NOTACCEPTING;
    }
    return MF_E_NOTACCEPTING;
}

__declspec(dllexport) HRESULT la_win_mf_receive(Codec* codec, const BYTE** bytes, DWORD* length,
                                                int64_t* ptsMs, UINT32* key) {
    if (codec->pending.empty()) {
        HRESULT hr;
        try {
            hr = codec->pull();
        } catch (const std::bad_alloc&) {
            return E_OUTOFMEMORY;
        }
        if (hr != S_OK) return hr;
    }
    codec->delivered = std::move(codec->pending.front());
    codec->pending.pop_front();
    *bytes = codec->delivered.bytes.data();
    *length = DWORD(codec->delivered.bytes.size());
    *ptsMs = codec->delivered.timestamp / 10000;
    *key = codec->delivered.key;
    return S_OK;
}

} // extern "C"
