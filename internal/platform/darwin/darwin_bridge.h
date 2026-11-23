#ifndef LETSASSIST_DARWIN_BRIDGE_H
#define LETSASSIST_DARWIN_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include "../../../native/macos/letsassist_capture_surface.h"
#include "../../../native/macos/letsassist_gpu_video.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Permissions & Capture (letsassist_capture.m) */
uint32_t la_capture_permission(int request);
int la_full_disk_permission(void);
int la_open_permission_settings(int permission);
uint32_t la_capture_display(uint32_t index, uint32_t *w, uint32_t *h);
uint32_t la_capture_display_info(uint32_t index, int32_t *left, int32_t *top,
                                 uint32_t *w, uint32_t *h, int32_t *primary);
int la_capture_open(uint32_t display, uint32_t fps, int showsCursor,
                    void **out, char *error, uint32_t capacity);
int la_capture_open_excluding_window(uint32_t display, uint32_t fps, int showsCursor,
                                     uint32_t excludedWindow, void **out,
                                     char *error, uint32_t capacity);
void la_capture_close(void *handle);
int la_capture_copy(void *handle, void *pixels, uint64_t bytes,
                    uint32_t *w, uint32_t *h, uint32_t *stride,
                    char *error, uint32_t capacity);

/* Input Injection (letsassist_capture.m) */
int la_input_permission(int request);
void *la_input_open(uint32_t display);
void la_input_enable(void *handle, int enabled);
int la_input_set_display(void *handle, uint32_t display);
void la_input_close(void *handle);
int la_input_inject(void *handle, uint32_t kind, uint32_t action, uint32_t button,
                    uint32_t x, uint32_t y, int32_t wheel,
                    uint32_t page, uint32_t usage, uint32_t codepoint);

/* Cursor Sampling (letsassist_cursor.m) */
int la_cursor_read(uint32_t display, uint32_t *state);
int la_cursor_image(uint8_t *pixels, uint32_t capacity, uint32_t *metrics);

/* Session Indicator & Wallpaper (letsassist_indicator.m / letsassist_wallpaper.m) */
typedef void (*LAIndicatorClick)(void *context);
void *la_indicator_open(uint32_t paddingX, uint32_t paddingY, uint32_t margin, uint32_t alpha);
uint32_t la_indicator_window(void *handle);
int la_indicator_visible(void *handle);
void la_indicator_set_border(void *handle, uint32_t display, int suspended);
void la_indicator_set_click(void *handle, LAIndicatorClick callback, void *context, int enabled);
void la_indicator_set_escape(void *handle, LAIndicatorClick callback, uint8_t background, uint8_t opacity, uint8_t ink, uint8_t inkOpacity);
int la_indicator_show(void *handle, const char *text);
void la_indicator_hide(void *handle);
void la_indicator_close(void *handle);

void *la_wallpaper_open(void);
int la_wallpaper_hide(void *handle);
int la_wallpaper_hidden(void *handle);
int la_wallpaper_restore(void *handle);
void la_wallpaper_close(void *handle);

/* Main-thread safe AppKit wrappers & helpers (darwin_vt_and_helpers.m) */
void *la_mac_indicator_open_mt(uint32_t *outWindowID, uint8_t background, uint8_t opacity, uint8_t ink, uint8_t inkOpacity);
int la_mac_indicator_show_mt(void *handle, const char *text);
void la_mac_indicator_hide_mt(void *handle);
void la_mac_indicator_close_mt(void *handle);
int la_mac_indicator_poll_escape(void);

void *la_mac_wallpaper_open_mt(void);
int la_mac_wallpaper_hide_mt(void *handle);
int la_mac_wallpaper_restore_mt(void *handle);
void la_mac_wallpaper_close_mt(void *handle);

double la_mac_seconds_since_local_mouse(void);
int la_indicator_local_pointer_recent(void);
int la_mac_os_major_version(void);

/* Display Mode Enumeration & Switching */
typedef struct {
    uint32_t width;
    uint32_t height;
    uint32_t pixel_width;
    uint32_t pixel_height;
    int32_t is_current;
} LAMacDisplayMode;

int la_mac_list_display_modes(uint32_t displayID, LAMacDisplayMode *outModes, int maxModes);
int la_mac_apply_display_mode(uint32_t displayID, uint32_t width, uint32_t height,
                              uint32_t pixelWidth, uint32_t pixelHeight);
int la_mac_display_layout(uint32_t displayID, uint32_t *outHeight, uint32_t *outTopInset);

/* CVPixelBuffer helpers for zero-copy & NV12/RGBA extraction */
int la_mac_cvbuf_copy_nv12(void *cvPixelBuffer,
                           uint8_t *dstY, int dstYCap, int *outYStride,
                           uint8_t *dstUV, int dstUVCap, int *outUVStride,
                           uint32_t *outW, uint32_t *outH);
int la_mac_cvbuf_copy_rgba(void *cvPixelBuffer, uint8_t *dstRGBA, int dstCap, int dstStride);
void la_mac_cvbuf_release(void *cvPixelBuffer);

/* Native VideoToolbox Annex-B Encoder & Decoder (works standalone without external FFmpeg dylibs,
   plus optional dlopen of libletsassist_video.dylib for libx264 software fallback) */
int la_vt_probe_codec(uint32_t codec, int *outHWDecode, int *outSWFallback);
int la_vt_probe_encode_hw(uint32_t codec);

void *la_vt_enc_open(uint32_t codec, int forceSoftware, uint32_t width, uint32_t height,
                     uint32_t fps, uint32_t bitrateBps, int *outIsHW, char *errBuf, uint32_t errCap);
int la_vt_enc_set_bitrate(void *enc, uint32_t bitrateBps);
enum { LA_VT_MAX_PENDING = 3 };
void la_vt_enc_output_notify(void *enc, uintptr_t ready_handle);
unsigned la_vt_enc_pending(void *enc);
int la_vt_enc_complete_pending(void *enc, int oldest_only);
int la_vt_enc_receive(void *enc, uint8_t **data, uint32_t *len, int *key, int64_t *pts,
                      char *error, uint32_t capacity);
int la_vt_enc_encode_surface(void *enc, void *surface, int64_t ptsMs, int forceKey,
                            uint8_t **outData, uint32_t *outLen, int *outKeyFrame,
                            char *errBuf, uint32_t errCap);
int la_vt_enc_encode_nv12(void *enc, const uint8_t *yPlane, int yStride,
                          const uint8_t *uvPlane, int uvStride,
                          uint32_t width, uint32_t height, int64_t ptsMs, int forceKey,
                          uint8_t **outData, uint32_t *outLen, int *outKeyFrame,
                          char *errBuf, uint32_t errCap);
int la_vt_enc_encode_bgra(void *enc, const uint8_t *bgra, int stride,
                          uint32_t width, uint32_t height, int64_t ptsMs, int forceKey,
                          uint8_t **outData, uint32_t *outLen, int *outKeyFrame,
                          char *errBuf, uint32_t errCap);
void la_vt_enc_close(void *enc);

void *la_vt_dec_open(uint32_t codec, int preferHW, uint32_t width, uint32_t height,
                     int *outIsHW, char *errBuf, uint32_t errCap);
int la_vt_dec_decode(void *dec, const uint8_t *annexB, uint32_t len, int64_t ptsMs,
                     void **outCVPixelBuffer, uint32_t *outW, uint32_t *outH,
                     int *outIsHW, char *errBuf, uint32_t errCap);
void la_vt_dec_close(void *dec);

/* Bundled FFmpeg decoder, with hardware acceleration disabled. */
int la_mac_sw_decoder_open(uint32_t codec, uint32_t width, uint32_t height,
                           void **out, char *error, uint32_t capacity);
int la_mac_sw_decoder_send(void *decoder, const uint8_t *data, uint32_t bytes, int64_t pts);
int la_mac_sw_decoder_receive(void *decoder, uint8_t **pixels, uint32_t *width,
                              uint32_t *height, uint32_t *stride, int64_t *pts);
const char *la_mac_sw_decoder_error(void *decoder);
void la_mac_sw_decoder_close(void *decoder);

#ifdef __cplusplus
}
#endif

#endif
