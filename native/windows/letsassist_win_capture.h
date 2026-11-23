#ifndef LETSASSIST_WIN_CAPTURE_H
#define LETSASSIST_WIN_CAPTURE_H

#include <stdint.h>

#ifdef _WIN32
#define LA_WIN_EXPORT __declspec(dllexport)
#else
#define LA_WIN_EXPORT __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t index;
    int32_t x;
    int32_t y;
    uint32_t width;
    uint32_t height;
    int32_t refresh_hz;
    int32_t primary;
    char name[64];
} LAWinMonitor;

LA_WIN_EXPORT int la_win_capture_open(void **out);
LA_WIN_EXPORT void la_win_capture_close(void *handle);
LA_WIN_EXPORT int la_win_capture_monitors(void *handle, LAWinMonitor *out, int maxMonitors);
LA_WIN_EXPORT int la_win_capture_select_monitor(void *handle, int index);

/* Returns: 1 = new frame copied into bgraOut, 0 = static desktop, <0 = error */
LA_WIN_EXPORT int la_win_capture_frame(void *handle, uint8_t *bgraOut, uint64_t capacity,
                                       uint32_t *outW, uint32_t *outH, uint32_t *outStride,
                                       uint64_t *outPtsMs, void **outD3DDevice);

/* Optional D3D11 path. -10 asks the caller to use the compatibility capture API. */
LA_WIN_EXPORT int la_win_capture_surface(void *capture, void **surface, uint32_t *width,
                                         uint32_t *height, uint64_t *timestamp);
LA_WIN_EXPORT void la_win_capture_surface_free(void *surface);
LA_WIN_EXPORT int la_win_capture_surface_bgra(void *surface, uint8_t *out, uint32_t stride);
LA_WIN_EXPORT int la_win_capture_surface_nv12(void *surface, uint32_t width, uint32_t height,
                                              void **device, void **texture);
LA_WIN_EXPORT int la_win_capture_surface_nv12_readback(void *surface, uint32_t width, uint32_t height,
                                                       uint8_t *out, uint64_t capacity);

LA_WIN_EXPORT void *la_win_video_open(void *parent);
LA_WIN_EXPORT void la_win_video_close(void *presenter);
LA_WIN_EXPORT int la_win_video_layout(void *presenter, const int32_t viewport[4],
                                      const int32_t cutouts[12], int visible);
/* Each cutout contains x, y, width, height, and corner radius (0 for a rectangle). */
LA_WIN_EXPORT int la_win_video_layout_v2(void *presenter, const int32_t viewport[4],
                                         const int32_t cutouts[25], int visible);
LA_WIN_EXPORT int la_win_video_present(void *presenter, void *device, void *texture,
                                       uint32_t slice, uint32_t width, uint32_t height,
                                       uint32_t colors);

/* The UI thread owns the child window. The rendering thread owns the renderer.
 * Layout visibility 2 shows the child before the rendering thread's first present. */
LA_WIN_EXPORT void *la_win_video_window(void *presenter);
LA_WIN_EXPORT void *la_win_video_renderer_open(void *window);
LA_WIN_EXPORT void la_win_video_renderer_close(void *renderer);
/* 2: shared texture, 1: decoder device, 0: busy, -1: use the pixel fallback. */
LA_WIN_EXPORT int la_win_video_renderer_present(void *renderer, void *device, void *texture,
                                                uint32_t slice, uint32_t width, uint32_t height,
                                                uint32_t colors, uintptr_t frame);

/* values[0]=visible, [1]=normX, [2]=normY, [3]=w, [4]=h, [5]=hx, [6]=hy, [7]=iw, [8]=ih, [9]=ihx, [10]=ihy, [11]=shape */
LA_WIN_EXPORT int la_win_capture_cursor(void *handle, uint32_t values[12],
                                        uint8_t *bgraPixels, uint32_t capacity);

#ifdef __cplusplus
}
#endif

#endif
