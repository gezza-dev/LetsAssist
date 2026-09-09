#ifndef LETSASSIST_FFMPEG_H
#define LETSASSIST_FFMPEG_H
#include <stdint.h>
#ifdef _WIN32
#define LA_EXPORT __declspec(dllexport)
#else
#define LA_EXPORT __attribute__((visibility("default")))
#endif
#ifdef __cplusplus
extern "C" {
#endif
/* ABI v3. Single owner thread per handle. No AV* structures cross this boundary.
   0=success, 1=need input/output, 2=end of stream, -1=error.
   Returned packet memory is borrowed until the next receive or close.
   Error buffers are caller-owned UTF-8. No C++ exceptions cross the ABI. */
LA_EXPORT uint32_t la_ffmpeg_abi(void);
LA_EXPORT int la_ffmpeg_open(uint32_t width, uint32_t height, uint32_t fps_num,
    uint32_t fps_den, uint32_t bitrate, void **handle, char *error, uint32_t capacity);
LA_EXPORT void la_ffmpeg_close(void *handle);
/* Windows-only borrowed COM device/texture pointers. The bridge retains its device;
   each successful send copies the texture into an owned GPU pool frame. */
LA_EXPORT int la_ffmpeg_open_d3d11(void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **handle,char *error,uint32_t capacity);
LA_EXPORT int la_ffmpeg_send_d3d11(void *handle,void *texture,int64_t pts,uint32_t key);
LA_EXPORT int la_ffmpeg_send(void *handle, const uint8_t *bgra, uint64_t bytes,
    uint32_t stride, int64_t timestamp_ms, uint32_t keyframe);
/* Packed NV12: Y rows followed by Height/2 interleaved UV rows; same stride. */
LA_EXPORT int la_ffmpeg_send_nv12(void *handle, const uint8_t *nv12, uint64_t bytes,
    uint32_t stride, int64_t timestamp_ms, uint32_t keyframe);
LA_EXPORT int la_ffmpeg_metrics(void *handle, uint64_t *frames,
    uint64_t *prepare_us, uint64_t *send_us, uint64_t *receive_us);
LA_EXPORT int la_ffmpeg_receive(void *handle, const uint8_t **data, uint32_t *bytes,
    int64_t *timestamp_ms, uint32_t *keyframe);
LA_EXPORT int la_ffmpeg_bitrate(void *handle, uint32_t bitrate);
LA_EXPORT int la_ffmpeg_drain(void *handle);
LA_EXPORT int la_ffmpeg_state(void *handle, uint32_t *requested_bps,
    uint32_t *accepted_bps, uint32_t *native_limit);
LA_EXPORT const char *la_ffmpeg_error(void *handle);
#ifdef __cplusplus
}
#endif
#endif
