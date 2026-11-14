#ifndef LETSASSIST_LINUX_DL_H
#define LETSASSIST_LINUX_DL_H

#include <stdint.h>
#include "../../../native/linux/letsassist_x11.h"

int la_lnx_init(void);
int la_lnx_has_capture_lib(void);
int la_lnx_has_video_lib(void);

/* Wayland wrappers */
void *la_lnx_wayland_open(uint32_t fps);
int la_lnx_wayland_state(void *h, char *err, uint32_t cap);
int la_lnx_wayland_geometry(void *h, int32_t *left, int32_t *top, uint32_t *w, uint32_t *hOut);
int64_t la_lnx_wayland_frame(void *h, void *pixels, uint64_t cap, uint32_t *w, uint32_t *hOut, uint64_t *ts);
int la_lnx_wayland_cursor(void *h, uint32_t values[11], void *pixels, uint32_t cap);
int la_lnx_wayland_main_window_control(void *h);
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

void *la_lnx_x11_indicator_open(void);
int la_lnx_x11_indicator_show(void *ind, int monitorIndex, int paused, const char *caption);
void la_lnx_x11_indicator_hide(void *ind);
int la_lnx_x11_indicator_poll_click(void *ind);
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
int la_lnx_enc_receive(void *enc, const uint8_t **data, uint32_t *bytes, int64_t *pts, uint32_t *key);
int la_lnx_enc_bitrate(void *enc, uint32_t rate);
void la_lnx_enc_close(void *enc);

int la_lnx_dec_open(uint32_t codec, uint32_t w, uint32_t h, uint32_t preferHW, void **out, char *err, uint32_t cap);
int la_lnx_dec_send(void *dec, const uint8_t *data, uint32_t bytes, int64_t pts);
int la_lnx_dec_receive_surface(void *dec, void **surface, uint8_t **pixels,
                               uint32_t *w, uint32_t *h, uint32_t *stride, int64_t *pts, uint32_t *hw);
int la_lnx_surface_rgba(void *surface, uint32_t w, uint32_t h, uint8_t *dstRGBA, uint32_t cap, uint32_t dstStride);
void la_lnx_surface_release(void *surface);
void la_lnx_dec_close(void *dec);

#endif
