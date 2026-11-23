//go:build linux

#define _GNU_SOURCE
#include "linux_dl.h"
#include <dlfcn.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static pthread_once_t g_init_once = PTHREAD_ONCE_INIT;
static void *g_cap_dl = NULL;
static void *g_vid_dl = NULL;

/* Capture symbols */
static void *(*fn_wl_open_session)(const char *, uint32_t, uint32_t, int, const char *);
static void *(*fn_wl_open_features)(const char *, uint32_t, uint32_t);
static void *(*fn_wl_open_dmabuf)(const char *, uint32_t, uint32_t);
static int (*fn_wl_shortcut_trigger)(void *, char *, uint32_t);
static int (*fn_wl_shortcut_poll)(void *);
static int (*fn_wl_notify_show)(void *, const char *, const char *, const char *);
static void (*fn_wl_notify_hide)(void *);
static int (*fn_wl_notify_poll)(void *);
static void *(*fn_wl_export_parent)(void *, void *, char *, uint32_t);
static void (*fn_wl_unexport_parent)(void *);
static const LADmaBuf *(*fn_wl_take_dmabuf)(void *, uint32_t *, uint32_t *, uint64_t *);
static void (*fn_wl_dmabuf_fallback)(const LADmaBuf *);
static void (*fn_wl_release_dmabuf)(const LADmaBuf *);
static int (*fn_wl_state)(void *, char *, uint32_t);
static int (*fn_wl_geometry)(void *, int32_t *, int32_t *, uint32_t *, uint32_t *);
static int (*fn_wl_update_geometry)(void *, int32_t, int32_t, uint32_t, uint32_t, uint32_t, uint32_t);
static int (*fn_wl_geometry_ready)(void *);
static int (*fn_wl_banner_rect)(void *, int32_t, int32_t, uint32_t, uint32_t);
static int64_t (*fn_wl_frame)(void *, void *, uint64_t, uint32_t *, uint32_t *, uint64_t *);
static int (*fn_wl_notify_events)(void *, void (*)(void *), void *);
static int (*fn_wl_cursor)(void *, uint32_t *, void *, uint32_t);
static uint64_t (*fn_wl_clipboard_sequence)(void *);
static int (*fn_wl_clipboard_read)(void *, char *, uint32_t, uint32_t *, uint64_t *);
static int (*fn_wl_clipboard_write)(void *, const char *, uint32_t, uint64_t *);
static int (*fn_wl_main_ctrl)(void *);
static uint32_t (*fn_wl_input_caps)(void *);
static int (*fn_wl_control)(void *, int);
static int (*fn_wl_inject)(void *, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, int32_t, uint32_t, uint32_t, uint32_t);
static void (*fn_wl_close)(void *);

static int (*fn_x11_available)(void);
static void *(*fn_x11_open)(void);
static void (*fn_x11_close)(void *);
static int (*fn_x11_monitors)(void *, LAX11Monitor *, int);
static int (*fn_x11_select_monitor)(void *, int);
static int (*fn_x11_frame)(void *, uint8_t *, uint64_t, uint32_t *, uint32_t *, uint32_t *, uint64_t *);
static int (*fn_x11_cursor)(void *, uint32_t *, uint8_t *, uint32_t);
static int (*fn_x11_control_enable)(void *, int);
static int (*fn_x11_inject)(void *, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, int32_t, uint32_t, uint32_t, uint32_t);
static int (*fn_x11_local_mouse)(void *);
static void *(*fn_x11_escape_open)(void);
static int (*fn_x11_escape_poll)(void *);
static void (*fn_x11_escape_close)(void *);
static void *(*fn_x11_ind_open)(uint8_t, uint8_t, uint8_t, uint8_t);
static int (*fn_x11_ind_measure)(void *, int, const char *, const char *, int *, int *);
static int (*fn_x11_ind_show_state)(void *, int);
static void (*fn_x11_ind_hide)(void *);
static void (*fn_x11_ind_pump)(void *);
static void (*fn_x11_ind_close)(void *);
static int (*fn_x11_list_modes)(void *, LAX11DisplayMode *, int);
static int (*fn_x11_apply_mode)(void *, uint32_t, uint32_t);

/* Video symbols */
static uint32_t (*fn_probe_h264)(char *, uint32_t);
static uint32_t (*fn_probe_hevc)(char *, uint32_t);
static uint32_t (*fn_sw_codecs)(void);
static int (*fn_enc_open_codec)(uint32_t, void *, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, void **, char *, uint32_t);
static int (*fn_enc_open_x264)(uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, void **, char *, uint32_t);
static int (*fn_enc_send)(void *, const uint8_t *, uint64_t, uint32_t, int64_t, uint32_t);
static int (*fn_enc_send_nv12)(void *, const uint8_t *, uint64_t, uint32_t, int64_t, uint32_t);
static int (*fn_enc_send_resized)(void *, const uint8_t *, uint64_t, uint32_t, uint32_t, uint32_t, int64_t, uint32_t, int);
static int (*fn_enc_send_dmabuf)(void *, const LADmaBuf *, int64_t, uint32_t);
static int (*fn_enc_resend_surface)(void *, int64_t, uint32_t);
static int (*fn_enc_snapshot_nv12)(void *, uint8_t *, uint64_t, uint32_t *, uint32_t *);
static int (*fn_enc_dmabuf_available)(void);
static int (*fn_enc_receive)(void *, const uint8_t **, uint32_t *, int64_t *, uint32_t *);
static int (*fn_enc_bitrate)(void *, uint32_t);
static const char *(*fn_enc_name)(void *);
static void (*fn_enc_close)(void *);

static int (*fn_dec_open)(uint32_t, uint32_t, uint32_t, uint32_t, void **, char *, uint32_t);
static int (*fn_dec_open_nvdec)(uint32_t, uint32_t, uint32_t, void **, char *, uint32_t);
static int (*fn_dec_send)(void *, const uint8_t *, uint32_t, int64_t);
static int (*fn_dec_recv_surf)(void *, void **, uint8_t **, uint32_t *, uint32_t *, uint32_t *, int64_t *, uint32_t *);
static int (*fn_surf_rgba)(void *, uint32_t, uint32_t, uint8_t *, uint32_t, uint32_t);
static void (*fn_surf_release)(void *);
static void (*fn_dec_close)(void *);
static void *(*fn_present_open)(uintptr_t, void *, int, int, int);
static int (*fn_present_frame)(void *, void *, int, int, int, int, int, const int32_t *);
static void (*fn_present_hide)(void *);
static void (*fn_present_close)(void *);
static int (*fn_present_toolbar)(void *, int, int, int, int, const uint8_t *, int, int);
static int (*fn_present_toolbar_bar)(void *, int, int, int, int, const uint8_t *, int, int);
static int (*fn_present_monitor)(void *, int, int, int, int, const uint8_t *, int, int);
static int (*fn_present_cursor)(void *, int, int, int, int, const uint8_t *, int, int);

static void *open_bundled_so(const char *soname) {
    char exe[PATH_MAX];
    ssize_t n = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
    if (n > 0) {
        exe[n] = '\0';
        char *slash = strrchr(exe, '/');
        if (slash) {
            *slash = '\0';
            char candidate[PATH_MAX + 128];
            const char *rel[] = { "%s/%s", "%s/../lib/letsassist/%s", "%s/../lib/%s" };
            for (size_t i = 0; i < 3; i++) {
                snprintf(candidate, sizeof(candidate), rel[i], exe, soname);
                void *dl = dlopen(candidate, RTLD_NOW | RTLD_LOCAL);
                if (dl) return dl;
            }
        }
    }
    char usrLib[256];
    snprintf(usrLib, sizeof(usrLib), "/usr/lib/letsassist/%s", soname);
    void *dl = dlopen(usrLib, RTLD_NOW | RTLD_LOCAL);
    if (dl) return dl;
    return dlopen(soname, RTLD_NOW | RTLD_LOCAL);
}

static void init_libs(void) {
    g_cap_dl = open_bundled_so("libletsassist_capture.so");
    if (g_cap_dl) {
        fn_wl_open_session = dlsym(g_cap_dl, "la_wayland_open_session");
        fn_wl_open_features = dlsym(g_cap_dl, "la_wayland_open_features");
        fn_wl_open_dmabuf = dlsym(g_cap_dl, "la_wayland_open_dmabuf");
        fn_wl_shortcut_trigger = dlsym(g_cap_dl, "la_wayland_shortcut_trigger");
        fn_wl_shortcut_poll = dlsym(g_cap_dl, "la_wayland_shortcut_poll");
        fn_wl_notify_show = dlsym(g_cap_dl, "la_wayland_notification_show");
        fn_wl_notify_hide = dlsym(g_cap_dl, "la_wayland_notification_hide");
        fn_wl_notify_poll = dlsym(g_cap_dl, "la_wayland_notification_poll");
        fn_wl_export_parent = dlsym(g_cap_dl, "la_wayland_export_parent");
        fn_wl_unexport_parent = dlsym(g_cap_dl, "la_wayland_unexport_parent");
        fn_wl_take_dmabuf = dlsym(g_cap_dl, "la_wayland_take_dmabuf");
        fn_wl_dmabuf_fallback = dlsym(g_cap_dl, "la_wayland_dmabuf_fallback");
        fn_wl_release_dmabuf = dlsym(g_cap_dl, "la_wayland_release_dmabuf");
        fn_wl_state = dlsym(g_cap_dl, "la_wayland_state");
        fn_wl_geometry = dlsym(g_cap_dl, "la_wayland_geometry");
        fn_wl_update_geometry = dlsym(g_cap_dl, "la_wayland_update_geometry");
        fn_wl_geometry_ready = dlsym(g_cap_dl, "la_wayland_geometry_ready");
        fn_wl_banner_rect = dlsym(g_cap_dl, "la_wayland_banner_rect");
        fn_wl_frame = dlsym(g_cap_dl, "la_wayland_frame");
        fn_wl_notify_events = dlsym(g_cap_dl, "la_wayland_notify_events");
        fn_wl_cursor = dlsym(g_cap_dl, "la_wayland_cursor");
        fn_wl_clipboard_sequence = dlsym(g_cap_dl, "la_wayland_clipboard_sequence");
        fn_wl_clipboard_read = dlsym(g_cap_dl, "la_wayland_clipboard_read");
        fn_wl_clipboard_write = dlsym(g_cap_dl, "la_wayland_clipboard_write");
        fn_wl_main_ctrl = dlsym(g_cap_dl, "la_wayland_main_window_control");
        fn_wl_input_caps = dlsym(g_cap_dl, "la_wayland_input_capabilities");
        fn_wl_control = dlsym(g_cap_dl, "la_wayland_control");
        fn_wl_inject = dlsym(g_cap_dl, "la_wayland_inject");
        fn_wl_close = dlsym(g_cap_dl, "la_wayland_close");

        fn_x11_available = dlsym(g_cap_dl, "la_x11_available");
        fn_x11_open = dlsym(g_cap_dl, "la_x11_open");
        fn_x11_close = dlsym(g_cap_dl, "la_x11_close");
        fn_x11_monitors = dlsym(g_cap_dl, "la_x11_monitors");
        fn_x11_select_monitor = dlsym(g_cap_dl, "la_x11_select_monitor");
        fn_x11_frame = dlsym(g_cap_dl, "la_x11_frame");
        fn_x11_cursor = dlsym(g_cap_dl, "la_x11_cursor");
        fn_x11_control_enable = dlsym(g_cap_dl, "la_x11_control_enable");
        fn_x11_inject = dlsym(g_cap_dl, "la_x11_inject");
        fn_x11_local_mouse = dlsym(g_cap_dl, "la_x11_local_mouse_override_active");
        fn_x11_escape_open = dlsym(g_cap_dl, "la_x11_escape_open");
        fn_x11_escape_poll = dlsym(g_cap_dl, "la_x11_escape_poll");
        fn_x11_escape_close = dlsym(g_cap_dl, "la_x11_escape_close");
        fn_x11_ind_open = dlsym(g_cap_dl, "la_x11_indicator_open_passive");
        fn_x11_ind_measure = dlsym(g_cap_dl, "la_x11_indicator_measure");
        fn_x11_ind_show_state = dlsym(g_cap_dl, "la_x11_indicator_show_state");
        fn_x11_ind_hide = dlsym(g_cap_dl, "la_x11_indicator_hide");
        fn_x11_ind_pump = dlsym(g_cap_dl, "la_x11_indicator_pump");
        fn_x11_ind_close = dlsym(g_cap_dl, "la_x11_indicator_close");
        fn_x11_list_modes = dlsym(g_cap_dl, "la_x11_list_modes");
        fn_x11_apply_mode = dlsym(g_cap_dl, "la_x11_apply_mode");
    }

    g_vid_dl = open_bundled_so("libletsassist_video.so");
    if (g_vid_dl) {
        fn_probe_h264 = dlsym(g_vid_dl, "la_ffmpeg_probe_h264");
        fn_probe_hevc = dlsym(g_vid_dl, "la_ffmpeg_probe_hevc");
        fn_sw_codecs = dlsym(g_vid_dl, "la_ffmpeg_software_codecs");
        fn_enc_open_codec = dlsym(g_vid_dl, "la_ffmpeg_open_codec");
        fn_enc_open_x264 = dlsym(g_vid_dl, "la_ffmpeg_open_x264");
        fn_enc_send = dlsym(g_vid_dl, "la_ffmpeg_send");
        fn_enc_send_nv12 = dlsym(g_vid_dl, "la_ffmpeg_send_nv12");
        fn_enc_send_resized = dlsym(g_vid_dl, "la_linux_encoder_send_resized");
        fn_enc_send_dmabuf = dlsym(g_vid_dl, "la_linux_encoder_dmabuf");
        fn_enc_resend_surface = dlsym(g_vid_dl, "la_linux_encoder_resend_surface");
        fn_enc_snapshot_nv12 = dlsym(g_vid_dl, "la_linux_encoder_snapshot_nv12");
        fn_enc_dmabuf_available = dlsym(g_vid_dl, "la_linux_encoder_dmabuf_available");
        fn_enc_receive = dlsym(g_vid_dl, "la_ffmpeg_receive");
        fn_enc_bitrate = dlsym(g_vid_dl, "la_ffmpeg_bitrate");
        fn_enc_name = dlsym(g_vid_dl, "la_ffmpeg_encoder_name");
        fn_enc_close = dlsym(g_vid_dl, "la_ffmpeg_close");

        fn_dec_open = dlsym(g_vid_dl, "la_linux_video_open");
        fn_dec_open_nvdec = dlsym(g_vid_dl, "la_linux_video_open_nvdec");
        fn_dec_send = dlsym(g_vid_dl, "la_linux_video_send");
        fn_dec_recv_surf = dlsym(g_vid_dl, "la_linux_video_receive_surface");
        fn_surf_rgba = dlsym(g_vid_dl, "la_linux_video_surface_rgba");
        fn_surf_release = dlsym(g_vid_dl, "la_linux_video_surface_release");
        fn_dec_close = dlsym(g_vid_dl, "la_linux_video_close");
        fn_present_open = dlsym(g_vid_dl, "la_linux_present_open");
        fn_present_frame = dlsym(g_vid_dl, "la_linux_present_frame");
        fn_present_hide = dlsym(g_vid_dl, "la_linux_present_hide");
        fn_present_close = dlsym(g_vid_dl, "la_linux_present_close");
        fn_present_toolbar = dlsym(g_vid_dl, "la_linux_present_toolbar");
        fn_present_toolbar_bar = dlsym(g_vid_dl, "la_linux_present_toolbar_bar");
        fn_present_monitor = dlsym(g_vid_dl, "la_linux_present_monitor");
        fn_present_cursor = dlsym(g_vid_dl, "la_linux_present_cursor");
    }
}

int la_lnx_init(void) { pthread_once(&g_init_once, init_libs); return (g_cap_dl != NULL || g_vid_dl != NULL) ? 1 : 0; }
int la_lnx_has_capture_lib(void) { pthread_once(&g_init_once, init_libs); return g_cap_dl != NULL ? 1 : 0; }
int la_lnx_has_video_lib(void) { pthread_once(&g_init_once, init_libs); return g_vid_dl != NULL ? 1 : 0; }

void *la_lnx_wayland_open(const char *parent, uint32_t fps, int notify_relative, int cursor_metadata, const char *shortcut_desc) {
    pthread_once(&g_init_once, init_libs);
    uint32_t flags = fn_wl_clipboard_sequence && fn_wl_clipboard_read && fn_wl_clipboard_write ? 1u : 0u;
    if (cursor_metadata) flags |= 2u;
    if (notify_relative) flags |= 4u;
    const int want_shortcut = shortcut_desc && shortcut_desc[0] != '\0' &&
        fn_wl_open_session && fn_wl_shortcut_trigger && fn_wl_shortcut_poll;
    if (want_shortcut) flags |= 8;
    const int want_dma = fn_wl_take_dmabuf && fn_wl_dmabuf_fallback && fn_wl_release_dmabuf &&
        fn_enc_send_dmabuf && fn_enc_dmabuf_available && fn_enc_dmabuf_available();
    if (fn_wl_open_session) {
        if (want_dma) {
            void *capture = fn_wl_open_session(parent, fps, flags, 1, want_shortcut ? shortcut_desc : NULL);
            if (capture) return capture;
        }
        return fn_wl_open_session(parent, fps, flags, 0, want_shortcut ? shortcut_desc : NULL);
    }
    if (fn_wl_open_dmabuf && want_dma) {
        void *capture = fn_wl_open_dmabuf(parent, fps, flags & ~8u);
        if (capture) return capture;
    }
    return fn_wl_open_features ? fn_wl_open_features(parent, fps, flags & ~8u) : NULL;
}
int la_lnx_wayland_shortcut_trigger(void *h, char *trigger, uint32_t cap) {
    return fn_wl_shortcut_trigger && h ? fn_wl_shortcut_trigger(h, trigger, cap) : 0;
}
int la_lnx_wayland_shortcut_poll(void *h) {
    return fn_wl_shortcut_poll && h ? fn_wl_shortcut_poll(h) : 0;
}
int la_lnx_wayland_notification_show(void *h, const char *summary, const char *body, const char *action_label) {
    return fn_wl_notify_show && h ? fn_wl_notify_show(h, summary, body, action_label) : -1;
}
void la_lnx_wayland_notification_hide(void *h) {
    if (fn_wl_notify_hide && h) fn_wl_notify_hide(h);
}
int la_lnx_wayland_notification_poll(void *h) {
    return fn_wl_notify_poll && h ? fn_wl_notify_poll(h) : 0;
}
void *la_lnx_wayland_export_parent(void *display, uintptr_t surface, char *out, uint32_t cap) {
    return fn_wl_export_parent && fn_wl_unexport_parent ? fn_wl_export_parent(display, (void *)surface, out, cap) : NULL;
}
void la_lnx_wayland_unexport_parent(void *handle) { fn_wl_unexport_parent(handle); }
int la_lnx_wayland_state(void *h, char *err, uint32_t cap) { return fn_wl_state ? fn_wl_state(h, err, cap) : -1; }
int la_lnx_wayland_geometry(void *h, int32_t *l, int32_t *t, uint32_t *w, uint32_t *hOut) { return fn_wl_geometry ? fn_wl_geometry(h, l, t, w, hOut) : -1; }
int la_lnx_wayland_update_geometry(void *h, int32_t l, int32_t t, uint32_t w, uint32_t ht, uint32_t pw, uint32_t ph) {
    return fn_wl_update_geometry ? fn_wl_update_geometry(h, l, t, w, ht, pw, ph) : -1;
}
int la_lnx_wayland_geometry_ready(void *h) { return fn_wl_geometry_ready ? fn_wl_geometry_ready(h) : -1; }
int la_lnx_wayland_banner_rect(void *h, int32_t l, int32_t t, uint32_t w, uint32_t ht) {
    return fn_wl_banner_rect ? fn_wl_banner_rect(h, l, t, w, ht) : -1;
}
int64_t la_lnx_wayland_frame(void *h, void *px, uint64_t cap, uint32_t *w, uint32_t *hOut, uint64_t *ts) { return fn_wl_frame ? fn_wl_frame(h, px, cap, w, hOut, ts) : -1; }
extern void letsAssistLinuxCaptureEvent(uintptr_t handle);
static void capture_event(void *context) {
    letsAssistLinuxCaptureEvent((uintptr_t)context);
}
int la_lnx_wayland_notify_events(void *h, uintptr_t handle) {
    return fn_wl_notify_events ? fn_wl_notify_events(h, handle ? capture_event : NULL, (void *)handle) : -1;
}
uintptr_t la_lnx_wayland_take_dmabuf(void *h, uint32_t *w, uint32_t *hOut, uint64_t *ts) {
    return fn_wl_take_dmabuf ? (uintptr_t)fn_wl_take_dmabuf(h, w, hOut, ts) : 0;
}
void la_lnx_wayland_dmabuf_fallback(uintptr_t image) { fn_wl_dmabuf_fallback((const LADmaBuf *)image); }
void la_lnx_wayland_release_dmabuf(uintptr_t image) { fn_wl_release_dmabuf((const LADmaBuf *)image); }
int la_lnx_wayland_cursor(void *h, uint32_t v[11], void *px, uint32_t cap) { return fn_wl_cursor ? fn_wl_cursor(h, v, px, cap) : 0; }
uint64_t la_lnx_wayland_clipboard_sequence(void *h) {
    return fn_wl_clipboard_sequence ? fn_wl_clipboard_sequence(h) : 0;
}
int la_lnx_wayland_clipboard_read(void *h, char *text, uint32_t cap, uint32_t *len, uint64_t *seq) {
    return fn_wl_clipboard_read ? fn_wl_clipboard_read(h, text, cap, len, seq) : -1;
}
int la_lnx_wayland_clipboard_write(void *h, const char *text, uint32_t len, uint64_t *seq) {
    return fn_wl_clipboard_write ? fn_wl_clipboard_write(h, text, len, seq) : -1;
}
int la_lnx_wayland_main_window_control(void *h) { return fn_wl_main_ctrl ? fn_wl_main_ctrl(h) : -1; }
uint32_t la_lnx_wayland_input_capabilities(void *h) { return fn_wl_input_caps ? fn_wl_input_caps(h) : 0; }
int la_lnx_wayland_control(void *h, int en) { return fn_wl_control ? fn_wl_control(h, en) : -1; }
int la_lnx_wayland_inject(void *h, uint32_t k, uint32_t a, uint32_t b, uint32_t x, uint32_t y, int32_t w, uint32_t p, uint32_t u, uint32_t cp) {
    return fn_wl_inject ? fn_wl_inject(h, k, a, b, x, y, w, p, u, cp) : -1;
}
void la_lnx_wayland_close(void *h) { if (fn_wl_close && h) fn_wl_close(h); }

int la_lnx_x11_available(void) { pthread_once(&g_init_once, init_libs); return fn_x11_available ? fn_x11_available() : 0; }
void *la_lnx_x11_open(void) { pthread_once(&g_init_once, init_libs); return fn_x11_open ? fn_x11_open() : NULL; }
void la_lnx_x11_close(void *h) { if (fn_x11_close && h) fn_x11_close(h); }
int la_lnx_x11_monitors(void *h, LAX11Monitor *out, int maxM) { return fn_x11_monitors ? fn_x11_monitors(h, out, maxM) : 0; }
int la_lnx_x11_select_monitor(void *h, int idx) { return fn_x11_select_monitor ? fn_x11_select_monitor(h, idx) : -1; }
int la_lnx_x11_frame(void *h, uint8_t *bgra, uint64_t cap, uint32_t *w, uint32_t *hOut, uint32_t *st, uint64_t *pts) {
    return fn_x11_frame ? fn_x11_frame(h, bgra, cap, w, hOut, st, pts) : -1;
}
int la_lnx_x11_cursor(void *h, uint32_t v[11], uint8_t *px, uint32_t cap) { return fn_x11_cursor ? fn_x11_cursor(h, v, px, cap) : 0; }
int la_lnx_x11_control_enable(void *h, int en) { return fn_x11_control_enable ? fn_x11_control_enable(h, en) : -1; }
int la_lnx_x11_inject(void *h, uint32_t k, uint32_t a, uint32_t b, uint32_t x, uint32_t y, int32_t w, uint32_t p, uint32_t u, uint32_t cp) {
    return fn_x11_inject ? fn_x11_inject(h, k, a, b, x, y, w, p, u, cp) : -1;
}
int la_lnx_x11_local_mouse_override(void *h) { return fn_x11_local_mouse ? fn_x11_local_mouse(h) : 0; }

void *la_lnx_x11_escape_open(void) {
    pthread_once(&g_init_once, init_libs);
    return fn_x11_escape_open && fn_x11_escape_poll && fn_x11_escape_close ? fn_x11_escape_open() : NULL;
}
int la_lnx_x11_escape_poll(void *h) { return fn_x11_escape_poll(h); }
void la_lnx_x11_escape_close(void *h) { fn_x11_escape_close(h); }
void *la_lnx_x11_indicator_open(uint8_t background, uint8_t opacity, uint8_t ink, uint8_t ink_opacity) {
    pthread_once(&g_init_once, init_libs);
    return fn_x11_ind_open ? fn_x11_ind_open(background, opacity, ink, ink_opacity) : NULL;
}
int la_lnx_x11_indicator_measure(void *ind, int max_width, const char *active, const char *paused, int *width, int *height) {
    return fn_x11_ind_measure ? fn_x11_ind_measure(ind, max_width, active, paused, width, height) : -1;
}
int la_lnx_x11_indicator_show_state(void *ind, int paused) {
    return fn_x11_ind_show_state ? fn_x11_ind_show_state(ind, paused) : -1;
}
void la_lnx_x11_indicator_hide(void *ind) { if (fn_x11_ind_hide && ind) fn_x11_ind_hide(ind); }
void la_lnx_x11_indicator_pump(void *ind) { if (fn_x11_ind_pump) fn_x11_ind_pump(ind); }
void la_lnx_x11_indicator_close(void *ind) { if (fn_x11_ind_close && ind) fn_x11_ind_close(ind); }

int la_lnx_x11_list_modes(void *h, LAX11DisplayMode *out, int maxM) { return fn_x11_list_modes ? fn_x11_list_modes(h, out, maxM) : 0; }
int la_lnx_x11_apply_mode(void *h, uint32_t w, uint32_t hOut) { return fn_x11_apply_mode ? fn_x11_apply_mode(h, w, hOut) : -1; }

uint32_t la_lnx_probe_h264(char *err, uint32_t cap) { pthread_once(&g_init_once, init_libs); return fn_probe_h264 ? fn_probe_h264(err, cap) : 0; }
uint32_t la_lnx_probe_hevc(char *err, uint32_t cap) { pthread_once(&g_init_once, init_libs); return fn_probe_hevc ? fn_probe_hevc(err, cap) : 0; }
uint32_t la_lnx_software_codecs(void) { pthread_once(&g_init_once, init_libs); return fn_sw_codecs ? fn_sw_codecs() : 0; }

int la_lnx_enc_open(uint32_t codec, int forceSW, uint32_t w, uint32_t h,
                    uint32_t fps, uint32_t bitrate, void **out, char *err, uint32_t cap) {
    pthread_once(&g_init_once, init_libs);
    if (forceSW) {
        if (codec == 0 && fn_enc_open_x264)
            return fn_enc_open_x264(w, h, fps ? fps : 30, 1, bitrate, out, err, cap);
        if (err && cap) snprintf(err, cap, "Only H.264 software encoding is available");
        return -1;
    }
    if (!fn_enc_open_codec) return -1;
    return fn_enc_open_codec(codec, NULL, w, h, fps ? fps : 30, 1, bitrate, out, err, cap);
}

int la_lnx_enc_send_bgra(void *enc, const uint8_t *bgra, uint64_t bytes, uint32_t stride, int64_t pts, uint32_t key) {
    return fn_enc_send ? fn_enc_send(enc, bgra, bytes, stride, pts, key) : -1;
}
int la_lnx_enc_send_nv12(void *enc, const uint8_t *nv12, uint64_t bytes, uint32_t stride, int64_t pts, uint32_t key) {
    return fn_enc_send_nv12 ? fn_enc_send_nv12(enc, nv12, bytes, stride, pts, key) : -1;
}
int la_lnx_enc_send_resized(void *enc, const uint8_t *data, uint64_t bytes, uint32_t stride,
                           uint32_t width, uint32_t height, int64_t pts, uint32_t key, int nv12) {
    return fn_enc_send_resized ? fn_enc_send_resized(enc, data, bytes, stride, width, height, pts, key, nv12) : -1;
}
int la_lnx_enc_send_dmabuf(void *enc, uintptr_t image, int64_t pts, uint32_t key) {
    return fn_enc_send_dmabuf ? fn_enc_send_dmabuf(enc, (const LADmaBuf *)image, pts, key) : LA_DMABUF_UNSUPPORTED;
}
int la_lnx_enc_has_surface_resend(void) {
    pthread_once(&g_init_once, init_libs);
    return fn_enc_resend_surface != NULL;
}
int la_lnx_enc_resend_surface(void *enc, int64_t pts, uint32_t key) {
    return fn_enc_resend_surface ? fn_enc_resend_surface(enc, pts, key) : LA_DMABUF_UNSUPPORTED;
}
int la_lnx_enc_snapshot_nv12(void *enc, uint8_t *dst, uint64_t bytes, uint32_t *w, uint32_t *h) {
    return fn_enc_snapshot_nv12 ? fn_enc_snapshot_nv12(enc, dst, bytes, w, h) : -1;
}
int la_lnx_enc_receive(void *enc, const uint8_t **data, uint32_t *bytes, int64_t *pts, uint32_t *key) {
    return fn_enc_receive ? fn_enc_receive(enc, data, bytes, pts, key) : -1;
}
int la_lnx_enc_bitrate(void *enc, uint32_t rate) { return fn_enc_bitrate ? fn_enc_bitrate(enc, rate) : -1; }
const char *la_lnx_enc_name(void *enc) { return fn_enc_name ? fn_enc_name(enc) : "unknown"; }
void la_lnx_enc_close(void *enc) { if (fn_enc_close && enc) fn_enc_close(enc); }

int la_lnx_dec_open(uint32_t codec, uint32_t w, uint32_t h, uint32_t backend, void **out, char *err, uint32_t cap) {
    pthread_once(&g_init_once, init_libs);
    if (backend == LA_LINUX_DECODER_NVDEC) {
        if (fn_dec_open_nvdec) return fn_dec_open_nvdec(codec, w, h, out, err, cap);
        if (err && cap) snprintf(err, cap, "NVDEC is unavailable in the bundled Linux video library");
        return -1;
    }
    return fn_dec_open ? fn_dec_open(codec, w, h, backend == LA_LINUX_DECODER_VAAPI, out, err, cap) : -1;
}
int la_lnx_dec_send(void *dec, const uint8_t *data, uint32_t bytes, int64_t pts) {
    return fn_dec_send ? fn_dec_send(dec, data, bytes, pts) : -1;
}
int la_lnx_dec_receive_surface(void *dec, void **surf, uint8_t **px, uint32_t *w, uint32_t *h, uint32_t *st, int64_t *pts, uint32_t *hw) {
    return fn_dec_recv_surf ? fn_dec_recv_surf(dec, surf, px, w, h, st, pts, hw) : -1;
}
int la_lnx_surface_rgba(uintptr_t surf, uint32_t w, uint32_t h, uint8_t *dst, uint32_t cap, uint32_t dstSt) {
    return fn_surf_rgba ? fn_surf_rgba((void *)surf, w, h, dst, cap, dstSt) : -1;
}
void la_lnx_surface_release(void *surf) { if (fn_surf_release && surf) fn_surf_release(surf); }
void la_lnx_dec_close(void *dec) { if (fn_dec_close && dec) fn_dec_close(dec); }

int la_lnx_has_gpu_presenter(void) {
    pthread_once(&g_init_once, init_libs);
    return fn_present_open && fn_present_frame && fn_present_hide && fn_present_close && fn_present_toolbar;
}
void *la_lnx_present_open(uintptr_t parent, void *wayland, int w, int h, int scale) {
    return fn_present_open(parent, wayland, w, h, scale);
}
int la_lnx_present_frame(void *p, uintptr_t f, int x, int y, int w, int h, int scale, const int32_t *cutouts) {
    return fn_present_frame(p, (void *)f, x, y, w, h, scale, cutouts);
}
void la_lnx_present_hide(void *p) { fn_present_hide(p); }
void la_lnx_present_close(void *p) { fn_present_close(p); }
int la_lnx_present_toolbar(void *p, int x, int y, int w, int h, const uint8_t *rgba, int sw, int sh) {
    return fn_present_toolbar(p, x, y, w, h, rgba, sw, sh);
}
int la_lnx_has_present_toolbar_bar(void) {
    pthread_once(&g_init_once, init_libs);
    return fn_present_toolbar_bar != NULL;
}
int la_lnx_present_toolbar_bar(void *p, int x, int y, int w, int h, const uint8_t *rgba, int sw, int sh) {
    return fn_present_toolbar_bar ? fn_present_toolbar_bar(p, x, y, w, h, rgba, sw, sh) : 0;
}
int la_lnx_has_present_monitor(void) {
    pthread_once(&g_init_once, init_libs);
    return fn_present_monitor != NULL;
}
int la_lnx_present_monitor(void *p, int x, int y, int w, int h, const uint8_t *rgba, int sw, int sh) {
    return fn_present_monitor ? fn_present_monitor(p, x, y, w, h, rgba, sw, sh) : 0;
}

int la_lnx_has_native_cursor(void) {
    pthread_once(&g_init_once, init_libs);
    return fn_present_cursor != NULL;
}
int la_lnx_present_cursor(void *p, int x, int y, int w, int h, const uint8_t *rgba, int sw, int sh) {
    return fn_present_cursor ? fn_present_cursor(p, x, y, w, h, rgba, sw, sh) : 0;
}
