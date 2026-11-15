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
/* Optional ABI v3 extension: 0 auto, 1 QSV, 2 AMF, 3 NVENC, 4 hardware MF.
   MF also accepts D3D11 NV12. Auto honors LETSASSIST_VIDEO_ENCODER=ffmpeg-qsv/amf/nvenc/mf. */
LA_EXPORT int la_ffmpeg_open_hardware(uint32_t backend,uint32_t codec,void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **handle,char *error,uint32_t capacity);
LA_EXPORT const char *la_ffmpeg_encoder_name(void *handle);
LA_EXPORT uint32_t la_ffmpeg_backend_available(uint32_t backend,uint32_t codec);
LA_EXPORT int la_ffmpeg_open_x264(uint32_t width,uint32_t height,uint32_t fps_num,
    uint32_t fps_den,uint32_t bitrate,void **handle,char *error,uint32_t capacity);
/* Codec selector: 0 H.264, 1 HEVC. Null device uses memory input. */
LA_EXPORT int la_ffmpeg_open_codec(uint32_t codec,void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **handle,char *error,uint32_t capacity);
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
/* -2 means the encoder must be reopened to apply the new bitrate. */
LA_EXPORT int la_ffmpeg_bitrate(void *handle, uint32_t bitrate);
LA_EXPORT int la_ffmpeg_drain(void *handle);
/* Runtime VDENC report: -1 unknown, 0 off, 1 on. ABI v3 optional extension. */
LA_EXPORT int la_ffmpeg_low_power(void *handle);
LA_EXPORT int la_ffmpeg_state(void *handle, uint32_t *requested_bps,
    uint32_t *accepted_bps, uint32_t *native_limit);
LA_EXPORT const char *la_ffmpeg_error(void *handle);
/* Independent decoder ABI v1; encoder ABI v3 stays unchanged.
   Handles are single-owner-thread. A received picture is owned by the caller
   and may outlive the decoder. Keep this DLL loaded until all pictures are freed.
   GPU getters borrow COM pointers for the lifetime of the picture; no MFT is used.
   BGRA materialization is optional and performs a readback for GPU pictures. */
LA_EXPORT uint32_t la_ffmpeg_decoder_abi(void);
/* Initialization probe: bit 0 encode, bit 1 GPU decode, bit 2 software decode. */
LA_EXPORT uint32_t la_ffmpeg_probe_hevc(char *error,uint32_t capacity);
LA_EXPORT int la_ffmpeg_decoder_open(uint32_t w,uint32_t h,uint32_t gpu,void **handle,char *error,uint32_t capacity);
LA_EXPORT int la_ffmpeg_decoder_open_codec(uint32_t codec,uint32_t w,uint32_t h,uint32_t gpu,void **handle,char *error,uint32_t capacity);
LA_EXPORT void la_ffmpeg_decoder_close(void *handle);
LA_EXPORT const char *la_ffmpeg_decoder_error(void *handle);
LA_EXPORT int la_ffmpeg_decoder_send(void *handle,const uint8_t *data,uint32_t bytes,int64_t pts);
LA_EXPORT int la_ffmpeg_decoder_receive(void *handle,void **picture,uint32_t *w,uint32_t *h,int64_t *pts,uint32_t *gpu);
LA_EXPORT int la_ffmpeg_decoder_drain(void *handle);
LA_EXPORT int la_ffmpeg_decoder_metrics(void *handle,uint64_t *gpu,uint64_t *cpu,uint64_t *readbacks);
LA_EXPORT void la_ffmpeg_picture_free(void *picture);
LA_EXPORT int la_ffmpeg_picture_gpu(void *picture,void **device,void **context,void **texture,uint32_t *slice);
/* GPU color flags: bit 0 = BT.709, bit 1 = full range; -1 for unsupported color matrices. */
LA_EXPORT int la_ffmpeg_picture_gpu_colors(void *picture);
LA_EXPORT int la_ffmpeg_picture_bgra(void *picture,uint8_t *dst,uint64_t bytes,uint32_t stride,char *error,uint32_t capacity);
#ifdef __cplusplus
}
#endif
#endif
