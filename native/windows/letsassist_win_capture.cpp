/* Windows x64 & ARM64 Screen + Cursor Capture DLL:
 * Primary: DXGI Desktop Duplication (IDXGIOutputDuplication + D3D11 staging)
 * Fallback: GDI BitBlt (without CAPTUREBLT so WDA_EXCLUDEFROMCAPTURE overlays stay invisible) */
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <dxgi1_2.h>
#include <wrl/client.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <vector>

#include "letsassist_win_capture.h"

using Microsoft::WRL::ComPtr;

namespace {

struct MonitorEntry {
    LAWinMonitor info;
    HMONITOR hmon;
    WCHAR deviceName[32];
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

            D3D_FEATURE_LEVEL flOut = D3D_FEATURE_LEVEL_11_0;
            const D3D_FEATURE_LEVEL fls[] = { D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0 };
            ComPtr<ID3D11Device> dev;
            ComPtr<ID3D11DeviceContext> ctx;
            if (FAILED(D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                                         D3D11_CREATE_DEVICE_BGRA_SUPPORT, fls, 2,
                                         D3D11_SDK_VERSION, dev.GetAddressOf(), &flOut, ctx.GetAddressOf()))) {
                return false;
            }
            ComPtr<IDXGIOutput1> out1;
            if (FAILED(output.As(&out1))) return false;
            ComPtr<IDXGIOutputDuplication> dupl;
            if (FAILED(out1->DuplicateOutput(dev.Get(), dupl.GetAddressOf()))) return false;

            c->d3dDevice = dev;
            c->d3dCtx = ctx;
            c->dupl = dupl;
            c->dxgiReady = true;
            return true;
        }
    }
    return false;
}

int capture_dxgi(WinCapture *c, uint8_t *bgraOut, uint64_t capacity,
                 uint32_t *outW, uint32_t *outH, uint32_t *outStride,
                 uint64_t *outPtsMs, void **outD3DDevice) {
    if (!c->dxgiReady && !init_dxgi_for_selected(c)) {
        return -10; /* Trigger GDI fallback */
    }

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
    /* SRCCOPY without CAPTUREBLT excludes WDA_EXCLUDEFROMCAPTURE indicator windows */
    BOOL ok = BitBlt(memDC, 0, 0, static_cast<int>(w), static_cast<int>(h), screenDC, m.x, m.y, SRCCOPY);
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

int la_win_capture_frame(void *handle, uint8_t *bgraOut, uint64_t capacity,
                         uint32_t *outW, uint32_t *outH, uint32_t *outStride,
                         uint64_t *outPtsMs, void **outD3DDevice) {
    if (!handle || !bgraOut) return -1;
    auto *c = static_cast<WinCapture *>(handle);
    std::lock_guard<std::mutex> lk(c->mu);
    if (outD3DDevice) *outD3DDevice = nullptr;

    int rc = capture_dxgi(c, bgraOut, capacity, outW, outH, outStride, outPtsMs, outD3DDevice);
    if (rc == -10) {
        rc = capture_gdi(c, bgraOut, capacity, outW, outH, outStride, outPtsMs);
    }
    return rc;
}

int la_win_capture_cursor(void *handle, uint32_t values[11],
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
    memset(values + 3, 0, 8 * sizeof(uint32_t));

    if (!inMon || !ci.hCursor || !bgraPixels) return 1;

    ICONINFO ii{};
    if (!GetIconInfo(ci.hCursor, &ii)) return 1;

    BITMAP bm{};
    HBITMAP srcBmp = ii.hbmColor ? ii.hbmColor : ii.hbmMask;
    if (srcBmp && GetObjectW(srcBmp, sizeof(bm), &bm) && bm.bmWidth > 0 && bm.bmHeight > 0) {
        uint32_t w = static_cast<uint32_t>(bm.bmWidth);
        uint32_t h = static_cast<uint32_t>(ii.hbmColor ? bm.bmHeight : bm.bmHeight / 2);
        if (w > 0 && h > 0 && w <= 96 && h <= 96 && capacity >= w * h * 4) {
            HDC dc = GetDC(nullptr);
            HDC mem = CreateCompatibleDC(dc);
            BITMAPINFO bmi{};
            bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
            bmi.bmiHeader.biWidth = static_cast<LONG>(w);
            bmi.bmiHeader.biHeight = -static_cast<LONG>(h);
            bmi.bmiHeader.biPlanes = 1;
            bmi.bmiHeader.biBitCount = 32;
            bmi.bmiHeader.biCompression = BI_RGB;
            void *bits = nullptr;
            HBITMAP dib = CreateDIBSection(mem, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
            if (dib && bits) {
                HGDIOBJ old = SelectObject(mem, dib);
                memset(bits, 0, w * h * 4);
                DrawIconEx(mem, 0, 0, ci.hCursor, static_cast<int>(w), static_cast<int>(h), 0, nullptr, DI_NORMAL);
                memcpy(bgraPixels, bits, w * h * 4);
                bool anyAlpha = false;
                for (uint32_t i = 3; i < w * h * 4; i += 4) {
                    if (bgraPixels[i] != 0) { anyAlpha = true; break; }
                }
                if (!anyAlpha) {
                    for (uint32_t i = 0; i < w * h * 4; i += 4) {
                        if (bgraPixels[i] || bgraPixels[i + 1] || bgraPixels[i + 2]) {
                            bgraPixels[i + 3] = 255;
                        }
                    }
                }
                uint32_t hx = ii.xHotspot < w ? ii.xHotspot : w - 1;
                uint32_t hy = ii.yHotspot < h ? ii.yHotspot : h - 1;
                values[3] = values[7] = w;
                values[4] = values[8] = h;
                values[5] = values[9] = hx;
                values[6] = values[10] = hy;
                SelectObject(mem, old);
            }
            if (dib) DeleteObject(dib);
            DeleteDC(mem);
            ReleaseDC(nullptr, dc);
        }
    }
    if (ii.hbmColor) DeleteObject(ii.hbmColor);
    if (ii.hbmMask) DeleteObject(ii.hbmMask);
    return 1;
}

} // extern "C"
