/* Windows x64 & ARM64 Screen + Cursor Capture DLL:
 * Primary: DXGI Desktop Duplication (IDXGIOutputDuplication + D3D11 staging)
 * Fallback: GDI BitBlt (without CAPTUREBLT so WDA_EXCLUDEFROMCAPTURE overlays stay invisible) */
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <dxgi1_2.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <utility>
#include <vector>

#include "letsassist_win_capture.h"
#include "letsassist_d3d11_video.h"
#include <memory>

using Microsoft::WRL::ComPtr;

namespace {

struct MonitorEntry {
    LAWinMonitor info;
    HMONITOR hmon;
    WCHAR deviceName[32];
};

struct CaptureSurface {
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<ID3D11Texture2D> bgra, nv12;
    std::shared_ptr<la_windows::VideoBlitter> blitter;
    UINT width = 0, height = 0;
    UINT nv12Width = 0, nv12Height = 0;
};

struct WinCapture {
    std::mutex mu;
    std::vector<MonitorEntry> monitors;
    int selected = 0;

    ComPtr<ID3D11Device> d3dDevice;
    ComPtr<ID3D11DeviceContext> d3dCtx;
    ComPtr<IDXGIOutputDuplication> dupl;
    ComPtr<ID3D11Texture2D> staging;
    uint32_t stagingW = 0;
    uint32_t stagingH = 0;
    bool dxgiReady = false;
    ULONGLONG dxgiRetryAfterMs = 0;
    std::shared_ptr<la_windows::VideoBlitter> blitter;

    uint64_t lastGdiHash = 0;
};

BOOL CALLBACK enum_monitors_proc(HMONITOR hMon, HDC, LPRECT, LPARAM lParam) {
    auto *list = reinterpret_cast<std::vector<MonitorEntry> *>(lParam);
    if (list->size() >= 16) return FALSE;
    MONITORINFOEXW mi{};
    mi.cbSize = sizeof(mi);
    if (!GetMonitorInfoW(hMon, &mi)) return TRUE;

    MonitorEntry e{};
    e.hmon = hMon;
    wcsncpy_s(e.deviceName, mi.szDevice, _TRUNCATE);
    e.info.index = static_cast<int32_t>(list->size());
    e.info.x = mi.rcMonitor.left;
    e.info.y = mi.rcMonitor.top;
    e.info.width = static_cast<uint32_t>(mi.rcMonitor.right - mi.rcMonitor.left);
    e.info.height = static_cast<uint32_t>(mi.rcMonitor.bottom - mi.rcMonitor.top);
    e.info.primary = (mi.dwFlags & MONITORINFOF_PRIMARY) ? 1 : 0;
    e.info.refresh_hz = 60;

    DEVMODEW dm{};
    dm.dmSize = sizeof(dm);
    if (EnumDisplaySettingsW(mi.szDevice, ENUM_CURRENT_SETTINGS, &dm)) {
        if (dm.dmPelsWidth > 0 && dm.dmPelsHeight > 0) {
            e.info.width = dm.dmPelsWidth;
            e.info.height = dm.dmPelsHeight;
        }
        if (dm.dmDisplayFrequency > 1) {
            e.info.refresh_hz = static_cast<int32_t>(dm.dmDisplayFrequency);
        }
    }
    WideCharToMultiByte(CP_UTF8, 0, mi.szDevice, -1, e.info.name, sizeof(e.info.name), nullptr, nullptr);
    list->push_back(e);
    return TRUE;
}

void reset_dxgi(WinCapture *c) {
    c->staging.Reset();
    c->stagingW = c->stagingH = 0;
    c->dupl.Reset();
    c->dxgiReady = false;
    c->blitter.reset();
}

bool init_dxgi_for_selected(WinCapture *c) {
    reset_dxgi(c);
    if (c->monitors.empty()) return false;
    const auto &target = c->monitors[c->selected];

    ComPtr<IDXGIFactory1> factory;
    if (FAILED(CreateDXGIFactory1(__uuidof(IDXGIFactory1), reinterpret_cast<void **>(factory.GetAddressOf())))) {
        return false;
    }

    for (UINT ai = 0;; ai++) {
        ComPtr<IDXGIAdapter1> adapter;
        if (factory->EnumAdapters1(ai, adapter.GetAddressOf()) == DXGI_ERROR_NOT_FOUND) break;
        for (UINT oi = 0;; oi++) {
            ComPtr<IDXGIOutput> output;
            if (adapter->EnumOutputs(oi, output.GetAddressOf()) == DXGI_ERROR_NOT_FOUND) break;
            DXGI_OUTPUT_DESC desc{};
            if (FAILED(output->GetDesc(&desc))) continue;
            if (desc.Monitor != target.hmon && wcscmp(desc.DeviceName, target.deviceName) != 0) continue;
            // Desktop Duplication returns an unrotated surface for portrait displays.
            if (desc.Rotation != DXGI_MODE_ROTATION_IDENTITY &&
                desc.Rotation != DXGI_MODE_ROTATION_UNSPECIFIED) return false;

            D3D_FEATURE_LEVEL flOut = D3D_FEATURE_LEVEL_11_0;
            const D3D_FEATURE_LEVEL fls[] = { D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0 };
            ComPtr<ID3D11Device> dev;
            ComPtr<ID3D11DeviceContext> ctx;
            auto create_device = [&](UINT flags) {
                return D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                    D3D11_CREATE_DEVICE_BGRA_SUPPORT | flags, fls, 2, D3D11_SDK_VERSION,
                    dev.ReleaseAndGetAddressOf(), &flOut, ctx.ReleaseAndGetAddressOf());
            };
            if (FAILED(create_device(D3D11_CREATE_DEVICE_VIDEO_SUPPORT)) && FAILED(create_device(0))) return false;
            ComPtr<IDXGIOutput1> out1;
            if (FAILED(output.As(&out1))) return false;
            ComPtr<IDXGIOutputDuplication> dupl;
            if (FAILED(out1->DuplicateOutput(dev.Get(), dupl.GetAddressOf()))) return false;

            c->d3dDevice = dev;
            c->d3dCtx = ctx;
            c->dupl = dupl;
            c->dxgiReady = true;
            if (la_windows::protect_context(dev.Get())) {
                c->blitter = std::make_shared<la_windows::VideoBlitter>();
            }
            return true;
        }
    }
    return false;
}

int capture_dxgi(WinCapture *c, uint8_t *bgraOut, uint64_t capacity,
                 uint32_t *outW, uint32_t *outH, uint32_t *outStride,
                 uint64_t *outPtsMs, void **outD3DDevice, void **surface = nullptr) {
    if (!c->dxgiReady) {
        ULONGLONG nowMs = GetTickCount64();
        if (nowMs < c->dxgiRetryAfterMs) {
            return -10; /* Cooldown active: stay on GDI fallback without re-creating D3D11 every frame */
        }
        if (!init_dxgi_for_selected(c)) {
            c->dxgiRetryAfterMs = nowMs + 5000;
            return -10; /* Trigger GDI fallback */
        }
        c->dxgiRetryAfterMs = 0;
    }

    if (surface && !c->blitter) return -10;

    DXGI_OUTDUPL_FRAME_INFO fi{};
    ComPtr<IDXGIResource> res;
    HRESULT hr = c->dupl->AcquireNextFrame(16, &fi, res.GetAddressOf());
    if (hr == DXGI_ERROR_WAIT_TIMEOUT) {
        return 0; /* Static desktop */
    }
    if (hr == DXGI_ERROR_ACCESS_LOST || hr == DXGI_ERROR_INVALID_CALL) {
        reset_dxgi(c);
        return -10;
    }
    if (FAILED(hr)) {
        return -10;
    }

    struct FrameReleaser {
        IDXGIOutputDuplication *d;
        ~FrameReleaser() { if (d) d->ReleaseFrame(); }
    } releaser{ c->dupl.Get() };

    if (fi.TotalMetadataBufferSize == 0 && fi.LastPresentTime.QuadPart == 0) {
        return 0;
    }

    ComPtr<ID3D11Texture2D> srcTex;
    if (FAILED(res.As(&srcTex))) return -10;

    D3D11_TEXTURE2D_DESC td{};
    srcTex->GetDesc(&td);
    uint32_t w = td.Width & ~1u;
    uint32_t h = td.Height & ~1u;
    if (surface) {
        if (w < 2 || h < 2 || td.SampleDesc.Count != 1 || td.ArraySize != 1) return -10;
        auto frame = std::make_unique<CaptureSurface>();
        D3D11_TEXTURE2D_DESC owned = td;
        owned.Usage = D3D11_USAGE_DEFAULT;
        // This texture is a copy target and a video processor input, not a shader resource.
        owned.BindFlags = 0;
        owned.CPUAccessFlags = 0;
        owned.MiscFlags = 0;
        if (FAILED(c->d3dDevice->CreateTexture2D(&owned, nullptr, &frame->bgra))) return -10;
        c->d3dCtx->CopyResource(frame->bgra.Get(), srcTex.Get());
        frame->device = c->d3dDevice;
        frame->context = c->d3dCtx;
        frame->blitter = c->blitter;
        frame->width = *outW = w;
        frame->height = *outH = h;
        *outPtsMs = GetTickCount64();
        *surface = frame.release();
        return 1;
    }
    if (w < 2 || h < 2 || capacity < static_cast<uint64_t>(w) * h * 4) return -2;

    if (!c->staging || c->stagingW != td.Width || c->stagingH != td.Height) {
        c->staging.Reset();
        D3D11_TEXTURE2D_DESC sd = td;
        sd.Usage = D3D11_USAGE_STAGING;
        sd.BindFlags = 0;
        sd.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        sd.MiscFlags = 0;
        if (FAILED(c->d3dDevice->CreateTexture2D(&sd, nullptr, c->staging.GetAddressOf()))) {
            return -10;
        }
        c->stagingW = td.Width;
        c->stagingH = td.Height;
    }

    c->d3dCtx->CopyResource(c->staging.Get(), srcTex.Get());
    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(c->d3dCtx->Map(c->staging.Get(), 0, D3D11_MAP_READ, 0, &mapped))) {
        return -10;
    }

    uint32_t dstStride = w * 4;
    for (uint32_t row = 0; row < h; row++) {
        memcpy(bgraOut + static_cast<size_t>(row) * dstStride,
               static_cast<const uint8_t *>(mapped.pData) + static_cast<size_t>(row) * mapped.RowPitch,
               dstStride);
    }
    c->d3dCtx->Unmap(c->staging.Get(), 0);

    *outW = w;
    *outH = h;
    *outStride = dstStride;
    *outPtsMs = GetTickCount64();
    if (outD3DDevice) *outD3DDevice = c->d3dDevice.Get();
    return 1;
}

int capture_gdi(WinCapture *c, uint8_t *bgraOut, uint64_t capacity,
                uint32_t *outW, uint32_t *outH, uint32_t *outStride, uint64_t *outPtsMs) {
    if (c->monitors.empty()) return -1;
    const auto &m = c->monitors[c->selected].info;
    uint32_t w = m.width & ~1u;
    uint32_t h = m.height & ~1u;
    if (w < 2 || h < 2 || capacity < static_cast<uint64_t>(w) * h * 4) return -2;

    HDC screenDC = GetDC(nullptr);
    if (!screenDC) return -3;
    HDC memDC = CreateCompatibleDC(screenDC);
    HBITMAP bmp = CreateCompatibleBitmap(screenDC, static_cast<int>(w), static_cast<int>(h));
    if (!memDC || !bmp) {
        if (bmp) DeleteObject(bmp);
        if (memDC) DeleteDC(memDC);
        ReleaseDC(nullptr, screenDC);
        return -3;
    }
    HGDIOBJ old = SelectObject(memDC, bmp);
    /* WDA_EXCLUDEFROMCAPTURE already excludes indicator overlays on Win10 2004+;
       CAPTUREBLT keeps WS_EX_LAYERED windows (tooltips, menus, toasts) visible. */
    BOOL ok = BitBlt(memDC, 0, 0, static_cast<int>(w), static_cast<int>(h), screenDC, m.x, m.y, SRCCOPY | CAPTUREBLT);
    if (ok) {
        BITMAPINFO bmi{};
        bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth = static_cast<LONG>(w);
        bmi.bmiHeader.biHeight = -static_cast<LONG>(h); /* Top-down */
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;
        ok = GetDIBits(memDC, bmp, 0, h, bgraOut, &bmi, DIB_RGB_COLORS) != 0;
    }
    SelectObject(memDC, old);
    DeleteObject(bmp);
    DeleteDC(memDC);
    ReleaseDC(nullptr, screenDC);
    if (!ok) return -3;

    uint64_t hash = 14695981039346656037ULL;
    uint32_t stride = w * 4;
    for (uint32_t row = 0; row < h; row += 2) {
        const auto *line = reinterpret_cast<const uint32_t *>(bgraOut + static_cast<size_t>(row) * stride);
        for (uint32_t col = 0; col < w; col += 8) {
            hash ^= line[col];
            hash *= 1099511628211ULL;
        }
    }
    if (hash == c->lastGdiHash && c->lastGdiHash != 0) {
        return 0;
    }
    c->lastGdiHash = hash;

    for (size_t i = 3; i < static_cast<size_t>(stride) * h; i += 4) {
        bgraOut[i] = 0xFF;
    }
    *outW = w;
    *outH = h;
    *outStride = stride;
    *outPtsMs = GetTickCount64();
    return 1;
}

void refresh_monitors(WinCapture *c) {
    c->monitors.clear();
    EnumDisplayMonitors(nullptr, nullptr, enum_monitors_proc, reinterpret_cast<LPARAM>(&c->monitors));
    if (c->monitors.empty()) {
        MonitorEntry fallback{};
        fallback.info.index = 0;
        fallback.info.width = static_cast<uint32_t>(GetSystemMetrics(SM_CXSCREEN));
        fallback.info.height = static_cast<uint32_t>(GetSystemMetrics(SM_CYSCREEN));
        fallback.info.refresh_hz = 60;
        fallback.info.primary = 1;
        snprintf(fallback.info.name, sizeof(fallback.info.name), "DISPLAY1");
        c->monitors.push_back(fallback);
    }
    if (c->selected >= static_cast<int>(c->monitors.size())) {
        c->selected = 0;
    }
}

LRESULT CALLBACK video_window_proc(HWND window, UINT message, WPARAM wp, LPARAM lp) {
    if (message == WM_NCHITTEST) return HTTRANSPARENT;
    if (message == WM_ERASEBKGND) return 1;
    return DefWindowProcW(window, message, wp, lp);
}

struct SharedVideoTexture {
    ComPtr<ID3D11Texture2D> source, opened;
    ComPtr<IDXGIKeyedMutex> sourceLock, openedLock;

    bool open(ID3D11Device *decoder, ID3D11Device *presenter, D3D11_TEXTURE2D_DESC desc) {
        desc.MipLevels = desc.ArraySize = 1;
        desc.Usage = D3D11_USAGE_DEFAULT;
        desc.BindFlags = desc.CPUAccessFlags = 0;
        desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX;
        ComPtr<IDXGIResource> resource;
        HANDLE handle = nullptr; // The legacy shared handle is owned by the texture.
        return SUCCEEDED(decoder->CreateTexture2D(&desc, nullptr, &source)) &&
               SUCCEEDED(source.As(&resource)) && SUCCEEDED(resource->GetSharedHandle(&handle)) && handle &&
               SUCCEEDED(source.As(&sourceLock)) &&
               SUCCEEDED(presenter->OpenSharedResource(handle, IID_PPV_ARGS(&opened))) &&
               SUCCEEDED(opened.As(&openedLock));
    }
};

struct VideoRenderer {
    explicit VideoRenderer(HWND hwnd, bool share) : window(hwnd), shareEnabled(share) {}

    HWND window;
    bool shareEnabled;
    ComPtr<ID3D11Device> decoder;
    ComPtr<ID3D11Device> device;
    ComPtr<IDXGISwapChain1> chain;
    ComPtr<ID3D11Texture2D> inputCopy;
    SharedVideoTexture shared;
    bool useInputCopy = false, shareFailed = false;
    la_windows::VideoBlitter blitter;
    UINT width = 0, height = 0;
    UINT sharedWidth = 0, sharedHeight = 0;
    uintptr_t uploadedFrame = 0, paintedFrame = 0;
    bool uploadPending = false;

    void useDevice(ID3D11Device *owner) {
        if (owner == device.Get()) return;
        chain.Reset();
        blitter = {};
        inputCopy.Reset();
        useInputCopy = false;
        paintedFrame = 0;
        if (device && device.Get() != decoder.Get()) {
            // A flip-model swap chain must be released before another one binds this HWND.
            ComPtr<ID3D11DeviceContext> context;
            device->GetImmediateContext(&context);
            context->Flush();
        }
        device = owner;
    }

    void prepareDevice(ID3D11Device *source, const D3D11_TEXTURE2D_DESC &desc) {
        if (decoder.Get() != source) {
            useDevice(nullptr);
            decoder = source;
            resetShared();
            shareFailed = !shareEnabled || !la_windows::protect_context(source);
        }
        if (shareFailed || desc.Format != DXGI_FORMAT_NV12 || desc.SampleDesc.Count != 1) {
            resetShared();
            useDevice(source);
            return;
        }
        if (shared.opened && sharedWidth == desc.Width && sharedHeight == desc.Height) return;

        ComPtr<ID3D11Device> separate;
        if (device && device.Get() != source) {
            separate = device;
        } else {
            ComPtr<IDXGIDevice> dxgi;
            ComPtr<IDXGIAdapter> adapter;
            if (SUCCEEDED(source->QueryInterface(IID_PPV_ARGS(&dxgi))) && SUCCEEDED(dxgi->GetAdapter(&adapter))) {
                D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                    D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
                    nullptr, 0, D3D11_SDK_VERSION, &separate, nullptr, nullptr);
            }
        }
        SharedVideoTexture next;
        if (separate && next.open(source, separate.Get(), desc)) {
            useDevice(separate.Get());
            shared = std::move(next);
            uploadPending = false;
            sharedWidth = desc.Width;
            sharedHeight = desc.Height;
        } else {
            disableSharing();
        }
    }

    void disableSharing() {
        shareFailed = true;
        resetShared();
        useDevice(decoder.Get());
    }

    void resetShared() {
        shared = {};
        uploadPending = false;
    }

    bool prepare(UINT w, UINT h) {
        if (chain && w == width && h == height) return true;
        auto *owner = device.Get();
        if (!chain) {
            if (owner == decoder.Get() && !la_windows::protect_context(owner)) return false;
            ComPtr<IDXGIDevice> dxgi;
            ComPtr<IDXGIAdapter> adapter;
            ComPtr<IDXGIFactory2> factory;
            if (FAILED(owner->QueryInterface(IID_PPV_ARGS(&dxgi))) ||
                FAILED(dxgi->GetAdapter(&adapter)) ||
                FAILED(adapter->GetParent(IID_PPV_ARGS(&factory)))) return false;
            DXGI_SWAP_CHAIN_DESC1 desc{};
            desc.Width = w;
            desc.Height = h;
            desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
            desc.SampleDesc.Count = 1;
            desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
            desc.BufferCount = 2;
            desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
            desc.Scaling = DXGI_SCALING_STRETCH;
            desc.AlphaMode = DXGI_ALPHA_MODE_IGNORE;
            if (FAILED(factory->CreateSwapChainForHwnd(owner, window, &desc, nullptr, nullptr, &chain))) return false;
            factory->MakeWindowAssociation(window, DXGI_MWA_NO_ALT_ENTER);
        } else if (FAILED(chain->ResizeBuffers(0, w, h, DXGI_FORMAT_UNKNOWN, 0))) {
            return false;
        }
        width = w;
        height = h;
        return true;
    }

    bool blitOnDecoder(ID3D11DeviceContext *context, ID3D11Texture2D *source, UINT slice,
                       const D3D11_TEXTURE2D_DESC &desc, ID3D11Texture2D *back,
                       UINT w, UINT h, UINT colors) {
        if (!useInputCopy && blitter.blit(device.Get(), context, source, slice, w, h,
                                          back, width, height, false, colors)) return true;
        D3D11_TEXTURE2D_DESC cached{};
        if (inputCopy) inputCopy->GetDesc(&cached);
        if (cached.Width != desc.Width || cached.Height != desc.Height || cached.Format != desc.Format) {
            inputCopy.Reset();
            auto copyDesc = desc;
            copyDesc.ArraySize = copyDesc.MipLevels = 1;
            copyDesc.Usage = D3D11_USAGE_DEFAULT;
            copyDesc.BindFlags = 0;
            copyDesc.MiscFlags = copyDesc.CPUAccessFlags = 0;
            if (FAILED(device->CreateTexture2D(&copyDesc, nullptr, &inputCopy))) return false;
        }
        context->CopySubresourceRegion(inputCopy.Get(), 0, 0, 0, 0, source,
                                       D3D11CalcSubresource(0, slice, desc.MipLevels), nullptr);
        useInputCopy = true;
        return blitter.blit(device.Get(), context, inputCopy.Get(), 0, w, h,
                            back, width, height, false, colors);
    }

    // S_FALSE means the shared surface is still in use. No DXGI or mutex wait
    // holds the decoder's immediate context across the video processor blit.
    HRESULT blitShared(ID3D11Texture2D *source, UINT subresource, ID3D11DeviceContext *context,
                       ID3D11Texture2D *back, UINT w, UINT h, UINT colors, uintptr_t frame) {
        if (uploadPending && uploadedFrame != frame) {
            // Drop a stale upload before trying to copy the newest decoded picture.
            HRESULT status = shared.openedLock->AcquireSync(1, 0);
            if (status != S_OK) return status == WAIT_TIMEOUT ? S_FALSE : E_FAIL;
            if (FAILED(shared.openedLock->ReleaseSync(0))) return E_FAIL;
            uploadPending = false;
        }
        if (!uploadPending) {
            HRESULT status = shared.sourceLock->AcquireSync(0, 0);
            if (status != S_OK) return status == WAIT_TIMEOUT ? S_FALSE : E_FAIL;
            ComPtr<ID3D11DeviceContext> decoderContext;
            decoder->GetImmediateContext(&decoderContext);
            decoderContext->CopySubresourceRegion(shared.source.Get(), 0, 0, 0, 0, source, subresource, nullptr);
            decoderContext->Flush();
            if (FAILED(shared.sourceLock->ReleaseSync(1))) return E_FAIL;
            uploadedFrame = frame;
            uploadPending = true;
        }

        HRESULT status = shared.openedLock->AcquireSync(1, 0);
        if (status != S_OK) return status == WAIT_TIMEOUT ? S_FALSE : E_FAIL;
        const bool drawn = blitter.blit(device.Get(), context, shared.opened.Get(), 0, w, h,
                                        back, width, height, false, colors);
        status = shared.openedLock->ReleaseSync(0);
        uploadPending = false;
        return drawn && SUCCEEDED(status) ? S_OK : E_FAIL;
    }

    int draw(ID3D11Device *owner, ID3D11Texture2D *source, UINT slice, UINT w, UINT h, UINT colors,
             uintptr_t frame) {
        if (!owner || !source || !w || !h || !IsWindow(window)) return -1;
        if (IsIconic(GetAncestor(window, GA_ROOT))) return 0;
        RECT viewport{};
        if (!GetClientRect(window, &viewport)) return -1;
        if (viewport.right <= 0 || viewport.bottom <= 0) return 0;
        const UINT outputWidth = std::min(w, static_cast<UINT>(viewport.right));
        const UINT outputHeight = std::min(h, static_cast<UINT>(viewport.bottom));
        D3D11_TEXTURE2D_DESC desc{};
        source->GetDesc(&desc);
        if (!desc.MipLevels || slice >= desc.ArraySize || w > desc.Width || h > desc.Height) return -1;
        prepareDevice(owner, desc);

        if (!frame || paintedFrame != frame || width != outputWidth || height != outputHeight) {
            const bool crossDevice = shared.opened != nullptr;
            HRESULT status = drawFrame(source, slice, desc, w, h, outputWidth, outputHeight, colors, frame);
            if (FAILED(status) && crossDevice) {
                disableSharing();
                status = drawFrame(source, slice, desc, w, h, outputWidth, outputHeight, colors, frame);
            }
            if (status == S_FALSE) return 0;
            if (FAILED(status)) return -1;
            paintedFrame = frame;
        }
        HRESULT status = chain->Present(0, DXGI_PRESENT_DO_NOT_WAIT);
        if (status == DXGI_ERROR_WAS_STILL_DRAWING || status == DXGI_STATUS_OCCLUDED) return 0;
        paintedFrame = 0;
        return FAILED(status) ? -1 : shared.opened ? 2 : 1;
    }

    HRESULT drawFrame(ID3D11Texture2D *source, UINT slice, const D3D11_TEXTURE2D_DESC &desc,
                      UINT w, UINT h, UINT outputWidth, UINT outputHeight, UINT colors, uintptr_t frame) {
        if (!prepare(outputWidth, outputHeight)) return E_FAIL;
        ComPtr<ID3D11Texture2D> back;
        if (FAILED(chain->GetBuffer(0, IID_PPV_ARGS(&back)))) return E_FAIL;
        ComPtr<ID3D11DeviceContext> context;
        device->GetImmediateContext(&context);
        if (shared.opened) {
            return blitShared(source, D3D11CalcSubresource(0, slice, desc.MipLevels),
                              context.Get(), back.Get(), w, h, colors, frame);
        }
        return blitOnDecoder(context.Get(), source, slice, desc, back.Get(), w, h, colors) ? S_OK : E_FAIL;
    }
};

struct VideoPresenter {
    HWND window = nullptr;
    std::unique_ptr<VideoRenderer> legacyRenderer;
    bool ready = false;
    bool requestedVisible = false;
    bool visible = false;
    int32_t viewport[4]{};
    int32_t cutouts[25]{};

    void show(bool value) {
        if (visible == value) return;
        ShowWindow(window, value ? SW_SHOWNOACTIVATE : SW_HIDE);
        visible = value;
    }
};

} // namespace

extern "C" {

int la_win_capture_open(void **out) {
    if (!out) return -1;
    try {
        auto *c = new WinCapture();
        refresh_monitors(c);
        init_dxgi_for_selected(c);
        *out = c;
        return 0;
    } catch (...) {
        return -1;
    }
}

void la_win_capture_close(void *handle) {
    if (!handle) return;
    auto *c = static_cast<WinCapture *>(handle);
    delete c;
}

int la_win_capture_monitors(void *handle, LAWinMonitor *out, int maxMonitors) {
    if (!handle || !out || maxMonitors <= 0) return 0;
    auto *c = static_cast<WinCapture *>(handle);
    std::lock_guard<std::mutex> lk(c->mu);
    refresh_monitors(c);
    int n = static_cast<int>(c->monitors.size());
    if (n > maxMonitors) n = maxMonitors;
    for (int i = 0; i < n; i++) {
        out[i] = c->monitors[i].info;
    }
    return n;
}

int la_win_capture_select_monitor(void *handle, int index) {
    if (!handle) return -1;
    auto *c = static_cast<WinCapture *>(handle);
    std::lock_guard<std::mutex> lk(c->mu);
    refresh_monitors(c);
    if (index < 0 || index >= static_cast<int>(c->monitors.size())) return -1;
    if (c->selected != index) {
        c->selected = index;
        c->lastGdiHash = 0;
        init_dxgi_for_selected(c);
    }
    return 0;
}

bool refresh_monitors_preserving_selected(WinCapture *c) {
    wchar_t prevName[32]{};
    bool hadSelected = !c->monitors.empty() && c->selected >= 0 && c->selected < static_cast<int>(c->monitors.size());
    if (hadSelected) {
        wcsncpy_s(prevName, c->monitors[c->selected].deviceName, _TRUNCATE);
    }
    std::vector<MonitorEntry> fresh;
    EnumDisplayMonitors(nullptr, nullptr, enum_monitors_proc, reinterpret_cast<LPARAM>(&fresh));
    if (fresh.empty()) {
        return false;
    }
    if (!hadSelected || prevName[0] == L'\0') {
        c->monitors = std::move(fresh);
        if (c->selected < 0 || c->selected >= static_cast<int>(c->monitors.size())) c->selected = 0;
        return true;
    }
    for (size_t i = 0; i < fresh.size(); i++) {
        if (wcscmp(fresh[i].deviceName, prevName) == 0) {
            c->monitors = std::move(fresh);
            c->selected = static_cast<int>(i);
            return true;
        }
    }
    return false;
}

int la_win_capture_frame(void *handle, uint8_t *bgraOut, uint64_t capacity,
                         uint32_t *outW, uint32_t *outH, uint32_t *outStride,
                         uint64_t *outPtsMs, void **outD3DDevice) {
    if (!handle || !bgraOut) return -1;
    auto *c = static_cast<WinCapture *>(handle);
    std::lock_guard<std::mutex> lk(c->mu);
    if (outD3DDevice) *outD3DDevice = nullptr;

    int rc = capture_dxgi(c, bgraOut, capacity, outW, outH, outStride, outPtsMs, outD3DDevice);
    if (rc == -10) {
        if (!refresh_monitors_preserving_selected(c)) {
            return -20; /* Selected monitor was detached. */
        }
        rc = capture_gdi(c, bgraOut, capacity, outW, outH, outStride, outPtsMs);
    }
    return rc;
}

int la_win_capture_surface(void *capture, void **surface, uint32_t *width,
                           uint32_t *height, uint64_t *timestamp) {
    if (!capture || !surface || !width || !height || !timestamp) return -1;
    *surface = nullptr;
    auto *c = static_cast<WinCapture *>(capture);
    std::lock_guard<std::mutex> lock(c->mu);
    try {
        return capture_dxgi(c, nullptr, 0, width, height, nullptr, timestamp, nullptr, surface);
    } catch (...) {
        return -10;
    }
}

void la_win_capture_surface_free(void *surface) {
    delete static_cast<CaptureSurface *>(surface);
}

int la_win_capture_surface_bgra(void *surface, uint8_t *out, uint32_t stride) {
    auto *frame = static_cast<CaptureSurface *>(surface);
    if (!frame || !out || stride < frame->width * 4) return -1;
    D3D11_TEXTURE2D_DESC desc{};
    frame->bgra->GetDesc(&desc);
    desc.Usage = D3D11_USAGE_STAGING;
    desc.BindFlags = desc.MiscFlags = 0;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    ComPtr<ID3D11Texture2D> staging;
    if (FAILED(frame->device->CreateTexture2D(&desc, nullptr, &staging))) return -1;
    frame->context->CopyResource(staging.Get(), frame->bgra.Get());
    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(frame->context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped))) return -1;
    for (UINT row = 0; row < frame->height; ++row) {
        memcpy(out + size_t(row) * stride,
               static_cast<const uint8_t *>(mapped.pData) + size_t(row) * mapped.RowPitch,
               frame->width * 4);
    }
    frame->context->Unmap(staging.Get(), 0);
    return 0;
}

int la_win_capture_surface_nv12(void *surface, uint32_t width, uint32_t height,
                                void **device, void **texture) {
    auto *frame = static_cast<CaptureSurface *>(surface);
    if (!frame || !frame->blitter || !device || !texture || !width || !height || ((width | height) & 1)) return -1;
    // A static desktop reuses its original BGRA surface across encoder reconfigurations.
    if (frame->nv12Width != width || frame->nv12Height != height) {
        D3D11_TEXTURE2D_DESC desc{};
        desc.Width = width;
        desc.Height = height;
        desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
        desc.Format = DXGI_FORMAT_NV12;
        desc.BindFlags = D3D11_BIND_RENDER_TARGET;
        ComPtr<ID3D11Texture2D> output;
        if (FAILED(frame->device->CreateTexture2D(&desc, nullptr, &output))) return -1;
        if (!frame->blitter->blit(frame->device.Get(), frame->context.Get(), frame->bgra.Get(), 0,
                          frame->width, frame->height, output.Get(), width, height, true)) return -1;
        frame->nv12 = output;
        frame->nv12Width = width;
        frame->nv12Height = height;
    }
    *device = frame->device.Get();
    *texture = frame->nv12.Get();
    return 0;
}

int la_win_capture_surface_nv12_readback(void *surface, uint32_t width, uint32_t height,
                                         uint8_t *out, uint64_t capacity) {
    if (!out || !width || !height || width > 8192 || height > 8192 ||
        capacity < uint64_t(width) * (height + height / 2)) return -1;
    void *device = nullptr, *texture = nullptr;
    if (la_win_capture_surface_nv12(surface, width, height, &device, &texture) != 0) return -1;
    auto *frame = static_cast<CaptureSurface *>(surface);
    auto *source = static_cast<ID3D11Texture2D *>(texture);
    D3D11_TEXTURE2D_DESC desc{};
    source->GetDesc(&desc);
    desc.Usage = D3D11_USAGE_STAGING;
    desc.BindFlags = desc.MiscFlags = 0;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    ComPtr<ID3D11Texture2D> staging;
    if (FAILED(frame->device->CreateTexture2D(&desc, nullptr, &staging))) return -1;
    frame->context->CopyResource(staging.Get(), source);
    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(frame->context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped))) return -1;
    if (mapped.RowPitch < width) {
        frame->context->Unmap(staging.Get(), 0);
        return -1;
    }
    for (UINT row = 0; row < height + height / 2; ++row) {
        memcpy(out + size_t(row) * width,
               static_cast<const uint8_t *>(mapped.pData) + size_t(row) * mapped.RowPitch, width);
    }
    frame->context->Unmap(staging.Get(), 0);
    return 0;
}

void *la_win_video_open(void *parent) {
    if (!parent) return nullptr;
    auto presenter = std::unique_ptr<VideoPresenter>(new (std::nothrow) VideoPresenter);
    if (!presenter) return nullptr;
    static constexpr wchar_t name[] = L"LetsAssistD3D11Video";
    HINSTANCE instance = GetModuleHandleW(nullptr);
    WNDCLASSW cls{};
    cls.hInstance = instance;
    cls.lpfnWndProc = video_window_proc;
    cls.lpszClassName = name;
    if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return nullptr;
    presenter->window = CreateWindowExW(WS_EX_NOACTIVATE, name, L"", WS_CHILD,
        0, 0, 1, 1, static_cast<HWND>(parent), nullptr, instance, nullptr);
    return presenter->window ? presenter.release() : nullptr;
}

void la_win_video_close(void *presenter) {
    auto p = std::unique_ptr<VideoPresenter>(static_cast<VideoPresenter *>(presenter));
    if (!p) return;
    p->legacyRenderer.reset();
    if (IsWindow(p->window)) DestroyWindow(p->window);
}

int la_win_video_layout(void *presenter, const int32_t viewport[4], const int32_t cutouts[12], int visible) {
    if (!cutouts) return -1;
    int32_t extended[25]{};
    for (int i = 0; i < 3; ++i) memcpy(extended + i*5, cutouts + i*4, 4 * sizeof(int32_t));
    return la_win_video_layout_v2(presenter, viewport, extended, visible);
}

int la_win_video_layout_v2(void *presenter, const int32_t viewport[4], const int32_t cutouts[25], int visible) {
    auto *p = static_cast<VideoPresenter *>(presenter);
    if (!p || !viewport || !cutouts || !IsWindow(p->window)) return -1;
    p->requestedVisible = visible && viewport[2] > 0 && viewport[3] > 0;
    const bool moved = memcmp(viewport, p->viewport, sizeof(p->viewport)) != 0;
    if (p->requestedVisible && (moved || memcmp(cutouts, p->cutouts, sizeof(p->cutouts)))) {
        HRGN region = CreateRectRgn(0, 0, viewport[2], viewport[3]);
        if (!region) return -1;
        for (int i = 0; i < 25; i += 5) {
            const auto x = cutouts[i], y = cutouts[i+1], w = cutouts[i+2], h = cutouts[i+3];
            if (w <= 0 || h <= 0) continue;
            const auto diameter = 2 * std::min(cutouts[i+4], std::min(w, h) / 2);
            HRGN cut = diameter > 0 ? CreateRoundRectRgn(x, y, x+w, y+h, diameter, diameter)
                                    : CreateRectRgn(x, y, x+w, y+h);
            if (!cut) { DeleteObject(region); return -1; }
            int result = CombineRgn(region, region, cut, RGN_DIFF);
            DeleteObject(cut);
            if (result == ERROR) { DeleteObject(region); return -1; }
        }
        if (!SetWindowRgn(p->window, region, FALSE)) { DeleteObject(region); return -1; }
        if (moved && !SetWindowPos(p->window, HWND_TOP, viewport[0], viewport[1], viewport[2], viewport[3],
                          SWP_NOACTIVATE | SWP_NOOWNERZORDER)) return -1;
        memcpy(p->viewport, viewport, sizeof(p->viewport));
        memcpy(p->cutouts, cutouts, sizeof(p->cutouts));
    }
    p->show(p->requestedVisible && (visible == 2 || p->ready || p->visible));
    return 0;
}

int la_win_video_present(void *presenter, void *device, void *texture,
                         uint32_t slice, uint32_t width, uint32_t height, uint32_t colors) {
    auto *p = static_cast<VideoPresenter *>(presenter);
    if (!p || !device || !texture || !width || !height) return -1;
    if (!p->requestedVisible) return 0;
    if (!p->legacyRenderer) {
        p->legacyRenderer.reset(new (std::nothrow) VideoRenderer(p->window, false));
        if (!p->legacyRenderer) return -1;
    }
    p->show(true);
    const int status = la_win_video_renderer_present(p->legacyRenderer.get(), device, texture,
                                                     slice, width, height, colors, 0);
    if (status > 0) p->ready = true;
    return status;
}

void *la_win_video_window(void *presenter) {
    auto *p = static_cast<VideoPresenter *>(presenter);
    return p ? p->window : nullptr;
}

void *la_win_video_renderer_open(void *window) {
    const auto hwnd = static_cast<HWND>(window);
    return IsWindow(hwnd) ? new (std::nothrow) VideoRenderer(hwnd, true) : nullptr;
}

void la_win_video_renderer_close(void *renderer) {
    delete static_cast<VideoRenderer *>(renderer);
}

int la_win_video_renderer_present(void *renderer, void *device, void *texture,
                                  uint32_t slice, uint32_t width, uint32_t height, uint32_t colors,
                                  uintptr_t frame) {
    auto *p = static_cast<VideoRenderer *>(renderer);
    if (!p) return -1;
    return p->draw(static_cast<ID3D11Device *>(device), static_cast<ID3D11Texture2D *>(texture),
                   slice, width, height, colors, frame);
}

static uint32_t classify_win_cursor(HCURSOR cur) {
    if (!cur) return 0;
    struct { LPCWSTR id; uint32_t shape; } known[] = {
        { IDC_ARROW,       0 },
        { IDC_IBEAM,       1 },
        { IDC_WAIT,        2 },
        { IDC_APPSTARTING, 2 },
        { IDC_CROSS,       3 },
        { IDC_SIZENWSE,    5 },
        { IDC_SIZENESW,    6 },
        { IDC_SIZEWE,      7 },
        { IDC_SIZENS,      8 },
        { IDC_SIZEALL,     9 },
        { IDC_NO,          10 },
        { IDC_HAND,        11 },
    };
    for (const auto &k : known) {
        if (cur == LoadCursorW(nullptr, k.id)) return k.shape;
    }
    return 0;
}

int la_win_capture_cursor(void *handle, uint32_t values[12],
                          uint8_t *bgraPixels, uint32_t capacity) {
    if (!handle || !values) return 0;
    auto *c = static_cast<WinCapture *>(handle);
    std::lock_guard<std::mutex> lk(c->mu);
    if (c->monitors.empty()) return 0;

    const auto &mon = c->monitors[c->selected].info;
    if (mon.width < 2 || mon.height < 2) return 0;

    CURSORINFO ci{};
    ci.cbSize = sizeof(ci);
    if (!GetCursorInfo(&ci)) return 0;

    int relX = ci.ptScreenPos.x - mon.x;
    int relY = ci.ptScreenPos.y - mon.y;
    bool inMon = (ci.flags & CURSOR_SHOWING) &&
                 relX >= 0 && relY >= 0 &&
                 static_cast<uint32_t>(relX) < mon.width &&
                 static_cast<uint32_t>(relY) < mon.height;
    values[0] = inMon ? 1 : 0;
    if (relX < 0) relX = 0;
    if (relY < 0) relY = 0;
    if (static_cast<uint32_t>(relX) >= mon.width) relX = static_cast<int>(mon.width) - 1;
    if (static_cast<uint32_t>(relY) >= mon.height) relY = static_cast<int>(mon.height) - 1;
    values[1] = static_cast<uint32_t>(static_cast<uint64_t>(relX) * 65535ULL / (mon.width - 1));
    values[2] = static_cast<uint32_t>(static_cast<uint64_t>(relY) * 65535ULL / (mon.height - 1));
    memset(values + 3, 0, 9 * sizeof(uint32_t));
    values[11] = classify_win_cursor(ci.hCursor);

    if (!inMon || !ci.hCursor || !bgraPixels) return 1;

    ICONINFO ii{};
    if (!GetIconInfo(ci.hCursor, &ii)) return 1;

    BITMAP bm{};
    HBITMAP srcBmp = ii.hbmColor ? ii.hbmColor : ii.hbmMask;
    if (srcBmp && GetObjectW(srcBmp, sizeof(bm), &bm) && bm.bmWidth > 0 && bm.bmHeight > 0) {
        uint32_t w = static_cast<uint32_t>(bm.bmWidth);
        uint32_t h = static_cast<uint32_t>(ii.hbmColor ? bm.bmHeight : bm.bmHeight / 2);
        if (w > 0 && h > 0 && w <= 256 && h <= 256) {
            uint32_t maxDim = w > h ? w : h;
            uint32_t outW = w, outH = h;
            if (maxDim > 96) {
                outW = (w * 96 + maxDim / 2) / maxDim;
                outH = (h * 96 + maxDim / 2) / maxDim;
                if (outW < 1) outW = 1;
                if (outH < 1) outH = 1;
            }
            if (capacity >= outW * outH * 4) {
                HDC dc = GetDC(nullptr);
                HDC colorDC = CreateCompatibleDC(dc);
                HDC maskDC = CreateCompatibleDC(dc);
                BITMAPINFO bmi{};
                bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
                bmi.bmiHeader.biWidth = static_cast<LONG>(outW);
                bmi.bmiHeader.biHeight = -static_cast<LONG>(outH);
                bmi.bmiHeader.biPlanes = 1;
                bmi.bmiHeader.biBitCount = 32;
                bmi.bmiHeader.biCompression = BI_RGB;
                void *colorBits = nullptr, *maskBits = nullptr;
                HBITMAP colorDib = CreateDIBSection(colorDC, &bmi, DIB_RGB_COLORS, &colorBits, nullptr, 0);
                HBITMAP maskDib = CreateDIBSection(maskDC, &bmi, DIB_RGB_COLORS, &maskBits, nullptr, 0);
                if (colorDib && colorBits && maskDib && maskBits) {
                    HGDIOBJ oldColor = SelectObject(colorDC, colorDib);
                    HGDIOBJ oldMask = SelectObject(maskDC, maskDib);
                    SetStretchBltMode(colorDC, HALFTONE);
                    SetStretchBltMode(maskDC, HALFTONE);
                    size_t byteCount = static_cast<size_t>(outW) * outH * 4;
                    memset(colorBits, 0, byteCount);
                    memset(maskBits, 0xFF, byteCount);
                    DrawIconEx(colorDC, 0, 0, ci.hCursor, static_cast<int>(outW), static_cast<int>(outH), 0, nullptr, DI_NORMAL);
                    DrawIconEx(maskDC, 0, 0, ci.hCursor, static_cast<int>(outW), static_cast<int>(outH), 0, nullptr, DI_MASK);
                    GdiFlush();

                    memcpy(bgraPixels, colorBits, byteCount);
                    const uint8_t *mask = static_cast<const uint8_t *>(maskBits);
                    bool anyAlpha = false;
                    for (size_t i = 3; i < byteCount; i += 4) {
                        if (bgraPixels[i] != 0) { anyAlpha = true; break; }
                    }
                    if (!anyAlpha) {
                        for (size_t i = 0; i < byteCount; i += 4) {
                            bool opaqueMask = (mask[i] == 0 && mask[i + 1] == 0 && mask[i + 2] == 0);
                            if (opaqueMask || bgraPixels[i] || bgraPixels[i + 1] || bgraPixels[i + 2]) {
                                bgraPixels[i + 3] = 255;
                            }
                        }
                    } else {
                        for (size_t i = 0; i < byteCount; i += 4) {
                            unsigned a = bgraPixels[i + 3];
                            if (a > 0 && a < 255) {
                                unsigned b = (bgraPixels[i] * 255U + a / 2U) / a;
                                unsigned g = (bgraPixels[i + 1] * 255U + a / 2U) / a;
                                unsigned r = (bgraPixels[i + 2] * 255U + a / 2U) / a;
                                bgraPixels[i]     = static_cast<uint8_t>(b > 255U ? 255U : b);
                                bgraPixels[i + 1] = static_cast<uint8_t>(g > 255U ? 255U : g);
                                bgraPixels[i + 2] = static_cast<uint8_t>(r > 255U ? 255U : r);
                            }
                        }
                    }
                    uint32_t hx = ii.xHotspot < w ? ii.xHotspot : w - 1;
                    uint32_t hy = ii.yHotspot < h ? ii.yHotspot : h - 1;
                    uint32_t outHx = (hx * outW) / w;
                    uint32_t outHy = (hy * outH) / h;
                    if (outHx >= outW) outHx = outW - 1;
                    if (outHy >= outH) outHy = outH - 1;
                    values[3] = w;
                    values[4] = h;
                    values[5] = hx;
                    values[6] = hy;
                    values[7] = outW;
                    values[8] = outH;
                    values[9] = outHx;
                    values[10] = outHy;
                    SelectObject(maskDC, oldMask);
                    SelectObject(colorDC, oldColor);
                }
                if (maskDib) DeleteObject(maskDib);
                if (colorDib) DeleteObject(colorDib);
                if (maskDC) DeleteDC(maskDC);
                if (colorDC) DeleteDC(colorDC);
                if (dc) ReleaseDC(nullptr, dc);
            }
        }
    }
    if (ii.hbmColor) DeleteObject(ii.hbmColor);
    if (ii.hbmMask) DeleteObject(ii.hbmMask);
    return 1;
}

} // extern "C"
