#ifndef LETSASSIST_LINUX_DL_H
#define LETSASSIST_LINUX_DL_H

#include <stdint.h>
#include "../../../native/linux/letsassist_x11.h"
#include "../../../native/linux/letsassist_dmabuf.h"

int la_lnx_init(void);
int la_lnx_has_capture_lib(void);
int la_lnx_has_video_lib(void);

/* Wayland wrappers */
void *la_lnx_wayland_open(const char *parent, uint32_t fps, int notify_relative, int cursor_metadata, const char *shortcut_desc);
int la_lnx_wayland_shortcut_trigger(void *h, char *trigger, uint32_t cap);
int la_lnx_wayland_shortcut_poll(void *h);
int la_lnx_wayland_notification_show(void *h, const char *summary, const char *body, const char *action_label);
void la_lnx_wayland_notification_hide(void *h);
int la_lnx_wayland_notification_poll(void *h);
void *la_lnx_wayland_export_parent(void *display, uintptr_t surface, char *out, uint32_t cap);
void la_lnx_wayland_unexport_parent(void *handle);
int la_lnx_wayland_state(void *h, char *err, uint32_t cap);
int la_lnx_wayland_geometry(void *h, int32_t *left, int32_t *top, uint32_t *w, uint32_t *hOut);
int la_lnx_wayland_update_geometry(void *h, int32_t left, int32_t top, uint32_t w, uint32_t height, uint32_t pixels_w, uint32_t pixels_h);
int la_lnx_wayland_geometry_ready(void *h);
int la_lnx_wayland_banner_rect(void *h, int32_t left, int32_t top, uint32_t width, uint32_t height);
int64_t la_lnx_wayland_frame(void *h, void *pixels, uint64_t cap, uint32_t *w, uint32_t *hOut, uint64_t *ts);
int la_lnx_wayland_notify_events(void *h, uintptr_t handle);
uintptr_t la_lnx_wayland_take_dmabuf(void *h, uint32_t *w, uint32_t *hOut, uint64_t *ts);
void la_lnx_wayland_dmabuf_fallback(uintptr_t image);
void la_lnx_wayland_release_dmabuf(uintptr_t image);
int la_lnx_wayland_cursor(void *h, uint32_t values[11], void *pixels, uint32_t cap);
uint64_t la_lnx_wayland_clipboard_sequence(void *h);
int la_lnx_wayland_clipboard_read(void *h, char *text, uint32_t cap, uint32_t *len, uint64_t *seq);
int la_lnx_wayland_clipboard_write(void *h, const char *text, uint32_t len, uint64_t *seq);
int la_lnx_wayland_main_window_control(void *h);
uint32_t la_lnx_wayland_input_capabilities(void *h);
int la_lnx_wayland_control(void *h, int enabled);
int la_lnx_wayland_inject(void *h, uint32_t kind, uint32_t action, uint32_t button,
                          uint32_t x, uint32_t y, int32_t wheel,
                          uint32_t page, uint32_t usage, uint32_t codepoint);
void la_lnx_wayland_close(void *h);

/* X11 wrappers */
int la_lnx_x11_available(void);
void *la_lnx_x11_open(void);
void la_lnx_x11_close(void *h);
int la_lnx_x11_monitors(void *h, LAX11Monitor *out, int maxMonitors);
int la_lnx_x11_select_monitor(void *h, int index);
int la_lnx_x11_frame(void *h, uint8_t *bgraOut, uint64_t cap,
                     uint32_t *outW, uint32_t *outH, uint32_t *outStride, uint64_t *outPtsMs);
int la_lnx_x11_cursor(void *h, uint32_t values[11], uint8_t *bgraPixels, uint32_t cap);
int la_lnx_x11_control_enable(void *h, int enabled);
int la_lnx_x11_inject(void *h, uint32_t kind, uint32_t action, uint32_t button,
                      uint32_t normX, uint32_t normY, int32_t wheel,
                      uint32_t page, uint32_t usage, uint32_t codepoint);
int la_lnx_x11_local_mouse_override(void *h);

void *la_lnx_x11_escape_open(void);
int la_lnx_x11_escape_poll(void *h);
void la_lnx_x11_escape_close(void *h);
void *la_lnx_x11_indicator_open(uint8_t background, uint8_t opacity, uint8_t ink, uint8_t ink_opacity);
int la_lnx_x11_indicator_measure(void *ind, int max_width, const char *active, const char *paused, int *width, int *height);
int la_lnx_x11_indicator_show_state(void *ind, int paused);
void la_lnx_x11_indicator_hide(void *ind);
void la_lnx_x11_indicator_pump(void *ind);
void la_lnx_x11_indicator_close(void *ind);

int la_lnx_x11_list_modes(void *h, LAX11DisplayMode *outModes, int maxModes);
int la_lnx_x11_apply_mode(void *h, uint32_t width, uint32_t height);

/* Video Encoder & Decoder wrappers (libletsassist_video.so) */
uint32_t la_lnx_probe_h264(char *err, uint32_t cap);
uint32_t la_lnx_probe_hevc(char *err, uint32_t cap);
uint32_t la_lnx_software_codecs(void);

int la_lnx_enc_open(uint32_t codec, int forceSW, uint32_t w, uint32_t h,
                    uint32_t fps, uint32_t bitrate, void **out, char *err, uint32_t cap);
int la_lnx_enc_send_bgra(void *enc, const uint8_t *bgra, uint64_t bytes, uint32_t stride, int64_t pts, uint32_t key);
int la_lnx_enc_send_nv12(void *enc, const uint8_t *nv12, uint64_t bytes, uint32_t stride, int64_t pts, uint32_t key);
int la_lnx_enc_send_resized(void *enc, const uint8_t *data, uint64_t bytes, uint32_t stride,
                           uint32_t width, uint32_t height, int64_t pts, uint32_t key, int nv12);
int la_lnx_enc_send_dmabuf(void *enc, uintptr_t image, int64_t pts, uint32_t key);
int la_lnx_enc_has_surface_resend(void);
int la_lnx_enc_resend_surface(void *enc, int64_t pts, uint32_t key);
int la_lnx_enc_snapshot_nv12(void *enc, uint8_t *dst, uint64_t bytes, uint32_t *w, uint32_t *h);
int la_lnx_enc_receive(void *enc, const uint8_t **data, uint32_t *bytes, int64_t *pts, uint32_t *key);
int la_lnx_enc_bitrate(void *enc, uint32_t rate);
const char *la_lnx_enc_name(void *enc);
void la_lnx_enc_close(void *enc);

enum {
    LA_LINUX_DECODER_SOFTWARE,
    LA_LINUX_DECODER_VAAPI,
    LA_LINUX_DECODER_NVDEC,
};
int la_lnx_dec_open(uint32_t codec, uint32_t w, uint32_t h, uint32_t backend, void **out, char *err, uint32_t cap);
int la_lnx_dec_send(void *dec, const uint8_t *data, uint32_t bytes, int64_t pts);
int la_lnx_dec_receive_surface(void *dec, void **surface, uint8_t **pixels,
                               uint32_t *w, uint32_t *h, uint32_t *stride, int64_t *pts, uint32_t *hw);
int la_lnx_surface_rgba(uintptr_t surface, uint32_t w, uint32_t h, uint8_t *dstRGBA, uint32_t cap, uint32_t dstStride);
void la_lnx_surface_release(void *surface);
void la_lnx_dec_close(void *dec);

int la_lnx_has_gpu_presenter(void);
void *la_lnx_present_open(uintptr_t parent, void *wayland, int w, int h, int scale);
int la_lnx_present_frame(void *, uintptr_t frame, int x, int y, int w, int h, int scale, const int32_t *cutouts);
void la_lnx_present_hide(void *);
void la_lnx_present_close(void *);
int la_lnx_present_toolbar(void *, int x, int y, int w, int h, const uint8_t *rgba, int sw, int sh);
int la_lnx_has_present_toolbar_bar(void);
int la_lnx_present_toolbar_bar(void *, int x, int y, int w, int h, const uint8_t *rgba, int sw, int sh);
int la_lnx_has_present_monitor(void);
int la_lnx_present_monitor(void *, int x, int y, int w, int h, const uint8_t *rgba, int sw, int sh);
int la_lnx_has_native_cursor(void);
int la_lnx_present_cursor(void *, int x, int y, int w, int h, const uint8_t *rgba, int sw, int sh);

#endif
