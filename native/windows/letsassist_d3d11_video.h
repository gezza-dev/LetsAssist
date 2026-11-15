#ifndef LETSASSIST_D3D11_VIDEO_H
#define LETSASSIST_D3D11_VIDEO_H

#include <d3d10.h>
#include <d3d11.h>
#include <dxgi1_2.h>
#include <wrl/client.h>

namespace la_windows {
using Microsoft::WRL::ComPtr;

inline bool protect_context(ID3D11Device *device) {
    ComPtr<ID3D10Multithread> lock;
    if (FAILED(device->QueryInterface(IID_PPV_ARGS(&lock)))) {
        ComPtr<ID3D11DeviceContext> context;
        device->GetImmediateContext(&context);
        if (FAILED(context.As(&lock))) return false;
    }
    lock->SetMultithreadProtected(TRUE);
    return true;
}

class VideoBlitter {
    ComPtr<ID3D11VideoDevice> device;
    ComPtr<ID3D11VideoContext> context;
    ComPtr<ID3D11VideoProcessorEnumerator> enumerator;
    ComPtr<ID3D11VideoProcessor> processor;
    UINT sourceWidth = 0, sourceHeight = 0, destWidth = 0, destHeight = 0;

public:
    bool blit(ID3D11Device *owner, ID3D11DeviceContext *immediate,
              ID3D11Texture2D *source, UINT slice, UINT sw, UINT sh,
              ID3D11Texture2D *target, UINT dw, UINT dh, bool toYuv, uint32_t colors = 0) {
        if (!device && FAILED(owner->QueryInterface(IID_PPV_ARGS(&device)))) return false;
        if (!context && FAILED(immediate->QueryInterface(IID_PPV_ARGS(&context)))) return false;
        if (!processor || sw != sourceWidth || sh != sourceHeight || dw != destWidth || dh != destHeight) {
            processor.Reset();
            enumerator.Reset();
            D3D11_VIDEO_PROCESSOR_CONTENT_DESC desc{};
            desc.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
            desc.InputFrameRate = desc.OutputFrameRate = {60, 1};
            desc.InputWidth = sw;
            desc.InputHeight = sh;
            desc.OutputWidth = dw;
            desc.OutputHeight = dh;
            desc.Usage = D3D11_VIDEO_USAGE_OPTIMAL_SPEED;
            if (FAILED(device->CreateVideoProcessorEnumerator(&desc, &enumerator))
                || FAILED(device->CreateVideoProcessor(enumerator.Get(), 0, &processor))) return false;
            sourceWidth = sw;
            sourceHeight = sh;
            destWidth = dw;
            destHeight = dh;
        }
        D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC inDesc{};
        inDesc.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
        inDesc.Texture2D.ArraySlice = slice;
        ComPtr<ID3D11VideoProcessorInputView> input;
        if (FAILED(device->CreateVideoProcessorInputView(source, enumerator.Get(), &inDesc, &input))) return false;

        D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC outDesc{};
        outDesc.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
        ComPtr<ID3D11VideoProcessorOutputView> output;
        if (FAILED(device->CreateVideoProcessorOutputView(target, enumerator.Get(), &outDesc, &output))) return false;

        RECT srcRect{0, 0, LONG(sw), LONG(sh)};
        RECT dstRect{0, 0, LONG(dw), LONG(dh)};
        context->VideoProcessorSetStreamFrameFormat(processor.Get(), 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
        context->VideoProcessorSetStreamAutoProcessingMode(processor.Get(), 0, FALSE);
        context->VideoProcessorSetStreamSourceRect(processor.Get(), 0, TRUE, &srcRect);
        context->VideoProcessorSetStreamDestRect(processor.Get(), 0, TRUE, &dstRect);
        context->VideoProcessorSetOutputTargetRect(processor.Get(), TRUE, &dstRect);
        D3D11_VIDEO_PROCESSOR_COLOR_SPACE rgb{};
        rgb.Nominal_Range = D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255;
        D3D11_VIDEO_PROCESSOR_COLOR_SPACE yuv{};
        yuv.YCbCr_Matrix = colors & 1;
        yuv.Nominal_Range = colors & 2 ? D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255
                                         : D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235;
        context->VideoProcessorSetStreamColorSpace(processor.Get(), 0, toYuv ? &rgb : &yuv);
        context->VideoProcessorSetOutputColorSpace(processor.Get(), toYuv ? &yuv : &rgb);
        D3D11_VIDEO_PROCESSOR_STREAM stream{};
        stream.Enable = TRUE;
        stream.pInputSurface = input.Get();
        return SUCCEEDED(context->VideoProcessorBlt(processor.Get(), output.Get(), 0, 1, &stream));
    }
};
}
#endif
