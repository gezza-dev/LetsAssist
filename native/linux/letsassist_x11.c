/* Pure X11 backend for LetsAssist (Ubuntu/Debian Xorg & XWayland desktops).
 * Zero Qt5 dependency: uses Xlib, MIT-SHM, XFixes, XTest, XRandR, and XShape. */
#include "letsassist_x11.h"
#include "letsassist_hid_evdev.h"

#include <X11/Xatom.h>
#include <X11/XKBlib.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/keysym.h>
#include <X11/extensions/XShm.h>
#include <X11/extensions/XTest.h>
#include <X11/extensions/Xfixes.h>
#include <X11/extensions/Xrandr.h>
#include <X11/extensions/shape.h>
#include <X11/extensions/Xrender.h>
#include <X11/extensions/XInput2.h>
#include <cairo-xlib.h>
#include <cairo-xlib-xrender.h>
#include <pango/pangocairo.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ipc.h>
#include <sys/shm.h>
#include <time.h>

static uint64_t now_ms_monotonic(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)ts.tv_nsec / 1000000ULL;
}

static int x11_ignore_error(Display *dpy, XErrorEvent *ev) {
    (void)dpy;
    (void)ev;
    return 0;
}

typedef struct {
    pthread_mutex_t lock;
    Display *dpy;
    Window root;
    int screen;

    LAX11Monitor monitors[16];
    int monitor_count;
    int selected_monitor;

    int use_shm;
    XImage *shm_img;
    XShmSegmentInfo shm_info;
    uint32_t shm_w;
    uint32_t shm_h;

    uint64_t last_hash;
    int control_enabled;
    uint8_t remote_modifiers;
    KeySym text_keysyms[256];

    int last_injected_x;
    int last_injected_y;
    int last_root_x;
    int last_root_y;
    uint64_t last_local_move_ms;
} LAX11Session;

static void destroy_shm(LAX11Session *s) {
    if (s->shm_img) {
        if (s->use_shm) {
            XShmDetach(s->dpy, &s->shm_info);
            XSync(s->dpy, False);
        }
        XDestroyImage(s->shm_img);
        s->shm_img = NULL;
        if (s->shm_info.shmaddr && s->shm_info.shmaddr != (char *)-1) {
            shmdt(s->shm_info.shmaddr);
        }
        memset(&s->shm_info, 0, sizeof(s->shm_info));
    }
    s->shm_w = 0;
    s->shm_h = 0;
}

static void refresh_monitors_locked(LAX11Session *s) {
    s->monitor_count = 0;
    XRRScreenResources *res = XRRGetScreenResourcesCurrent(s->dpy, s->root);
    if (res) {
        RROutput primaryOut = XRRGetOutputPrimary(s->dpy, s->root);
        for (int i = 0; i < res->noutput && s->monitor_count < 16; i++) {
            XRROutputInfo *oi = XRRGetOutputInfo(s->dpy, res, res->outputs[i]);
            if (!oi) continue;
            if (oi->connection == RR_Connected && oi->crtc != 0) {
                XRRCrtcInfo *ci = XRRGetCrtcInfo(s->dpy, res, oi->crtc);
                if (ci && ci->width > 0 && ci->height > 0) {
                    LAX11Monitor *m = &s->monitors[s->monitor_count];
                    m->index = s->monitor_count;
                    m->x = ci->x;
                    m->y = ci->y;
                    m->width = ci->width;
                    m->height = ci->height;
                    m->refresh_hz = 60;
                    m->primary = (res->outputs[i] == primaryOut) ? 1 : (s->monitor_count == 0 ? 1 : 0);
                    snprintf(m->name, sizeof(m->name), "%.*s", oi->nameLen, oi->name ? oi->name : "X11");
                    for (int k = 0; k < res->nmode; k++) {
                        if (res->modes[k].id == ci->mode && res->modes[k].hTotal && res->modes[k].vTotal) {
                            double hz = (double)res->modes[k].dotClock / ((double)res->modes[k].hTotal * (double)res->modes[k].vTotal);
                            if (hz >= 20.0 && hz <= 360.0) m->refresh_hz = (int32_t)(hz + 0.5);
                            break;
                        }
                    }
                    s->monitor_count++;
                }
                if (ci) XRRFreeCrtcInfo(ci);
            }
            XRRFreeOutputInfo(oi);
        }
        XRRFreeScreenResources(res);
    }
    if (s->monitor_count == 0) {
        LAX11Monitor *m = &s->monitors[0];
        m->index = 0;
        m->x = 0;
        m->y = 0;
        m->width = (uint32_t)DisplayWidth(s->dpy, s->screen);
        m->height = (uint32_t)DisplayHeight(s->dpy, s->screen);
        m->refresh_hz = 60;
        m->primary = 1;
        snprintf(m->name, sizeof(m->name), "Display 1");
        s->monitor_count = 1;
    }
    if (s->selected_monitor >= s->monitor_count) {
        s->selected_monitor = 0;
    }
}

static int mapping_matches(const KeySym *mapping, int levels, KeySym symbol) {
    if (mapping[0] != symbol) return 0;
    for (int i = 1; i < levels; i++) {
        if (mapping[i] != NoSymbol && mapping[i] != symbol) return 0;
    }
    return 1;
}

static int keycode_produces(Display *dpy, KeyCode key, unsigned modifiers, KeySym symbol) {
    unsigned consumed;
    KeySym actual;
    return XkbLookupKeySym(dpy, key, modifiers, &consumed, &actual) && actual == symbol;
}

static KeyCode text_keycode(LAX11Session *s, KeySym symbol, KeyCode chord[2]) {
    Display *dpy = s->dpy;
    XEvent event;
    while (XCheckTypedEvent(dpy, MappingNotify, &event)) XRefreshKeyboardMapping(&event.xmapping);

    // A keysym can exist in the layout only as a shifted or AltGr character.
    // Reuse a keycode only when a normal press actually yields that symbol.
    KeyCode key = XKeysymToKeycode(dpy, symbol);
    XkbStateRec state;
    if (key && XkbGetState(dpy, XkbUseCoreKbd, &state) == Success) {
        unsigned mods = XkbBuildCoreState(state.mods, state.group);
        if (keycode_produces(dpy, key, mods, symbol)) return key;

        unsigned level3 = XkbKeysymToModifiers(dpy, XK_ISO_Level3_Shift);
        KeyCode shift_key = XKeysymToKeycode(dpy, XK_Shift_L);
        KeyCode level3_key = XKeysymToKeycode(dpy, XK_ISO_Level3_Shift);
        // Prefer the receiver's existing Shift and AltGr levels, reserving
        // unmapped keycodes for symbols that its layout cannot produce.
        unsigned shift = shift_key && !(mods & ShiftMask) ? ShiftMask : 0;
        if (!level3_key || (mods & level3)) level3 = 0;
        if (shift && keycode_produces(dpy, key, mods | shift, symbol)) {
            chord[0] = shift_key;
            return key;
        }
        if (level3 && keycode_produces(dpy, key, mods | level3, symbol)) {
            chord[0] = level3_key;
            return key;
        }
        if (shift && level3 && keycode_produces(dpy, key, mods | shift | level3, symbol)) {
            chord[0] = shift_key;
            chord[1] = level3_key;
            return key;
        }
    }

    int first, last, levels;
    XDisplayKeycodes(dpy, &first, &last);
    KeySym *map = XGetKeyboardMapping(dpy, (KeyCode)first, last - first + 1, &levels);
    if (!map) return 0;
    key = 0;
    for (int kc = last; kc >= first; kc--) {
        const KeySym *mapping = map + (kc - first) * levels;
        if (s->text_keysyms[kc] == symbol && mapping_matches(mapping, levels, symbol)) {
            XFree(map);
            return (KeyCode)kc;
        }
        if (!key && mapping_matches(mapping, levels, NoSymbol)) key = (KeyCode)kc;
    }
    XFree(map);
    if (key) {
        // Keep the mapping stable for queued key events in the receiving app.
        KeySym syms[] = {symbol, symbol};
        XChangeKeyboardMapping(dpy, key, 2, syms, 1);
        s->text_keysyms[key] = symbol;
    }
    return key;
}

static void restore_text_keycodes(LAX11Session *s) {
    int first, last, levels;
    XDisplayKeycodes(s->dpy, &first, &last);
    KeySym *map = XGetKeyboardMapping(s->dpy, (KeyCode)first, last - first + 1, &levels);
    if (!map) return;
    for (int kc = first; kc <= last; kc++) {
        KeySym symbol = s->text_keysyms[kc];
        if (!symbol || !mapping_matches(map + (kc - first) * levels, levels, symbol)) continue;
        KeySym empty[] = {NoSymbol, NoSymbol};
        XChangeKeyboardMapping(s->dpy, kc, 2, empty, 1);
    }
    XFree(map);
}

static void post_remote_modifiers(LAX11Session *s, int pressed) {
    for (unsigned i = 0; i < 8; i++) {
        if (s->remote_modifiers & (1u << i)) {
            XTestFakeKeyEvent(s->dpy, hid_evdev[0xe0 + i] + 8u, pressed, CurrentTime);
        }
    }
}

int la_x11_available(void) {
    const char *dispName = getenv("DISPLAY");
    if (!dispName || !dispName[0]) return 0;
    Display *dpy = XOpenDisplay(NULL);
    if (!dpy) return 0;
    XCloseDisplay(dpy);
    return 1;
}

static pthread_once_t xinit_once = PTHREAD_ONCE_INIT;

static void init_xlib_threads(void) { XInitThreads(); }

void *la_x11_open(void) {
    pthread_once(&xinit_once, init_xlib_threads);
    XSetErrorHandler(x11_ignore_error);

    Display *dpy = XOpenDisplay(NULL);
    if (!dpy) return NULL;

    LAX11Session *s = (LAX11Session *)calloc(1, sizeof(LAX11Session));
    if (!s) {
        XCloseDisplay(dpy);
        return NULL;
    }
    pthread_mutex_init(&s->lock, NULL);
    s->dpy = dpy;
    s->screen = DefaultScreen(dpy);
    s->root = RootWindow(dpy, s->screen);
    s->use_shm = XShmQueryExtension(dpy) ? 1 : 0;
    s->last_injected_x = -1;
    s->last_injected_y = -1;
    s->last_root_x = -1;
    s->last_root_y = -1;
    refresh_monitors_locked(s);
    return s;
}

void la_x11_close(void *handle) {
    if (!handle) return;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);
    destroy_shm(s);
    if (s->dpy) {
        post_remote_modifiers(s, False);
        restore_text_keycodes(s);
        XCloseDisplay(s->dpy);
        s->dpy = NULL;
    }
    pthread_mutex_unlock(&s->lock);
    pthread_mutex_destroy(&s->lock);
    free(s);
}

int la_x11_monitors(void *handle, LAX11Monitor *out, int maxMonitors) {
    if (!handle || !out || maxMonitors <= 0) return 0;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);
    refresh_monitors_locked(s);
    int n = s->monitor_count < maxMonitors ? s->monitor_count : maxMonitors;
    memcpy(out, s->monitors, (size_t)n * sizeof(LAX11Monitor));
    pthread_mutex_unlock(&s->lock);
    return n;
}

int la_x11_select_monitor(void *handle, int index) {
    if (!handle) return -1;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);
    refresh_monitors_locked(s);
    if (index < 0 || index >= s->monitor_count) {
        pthread_mutex_unlock(&s->lock);
        return -1;
    }
    if (s->selected_monitor != index) {
        s->selected_monitor = index;
        destroy_shm(s);
        s->last_hash = 0;
    }
    pthread_mutex_unlock(&s->lock);
    return 0;
}

static int ensure_shm_locked(LAX11Session *s, uint32_t w, uint32_t h) {
    if (!s->use_shm) return 0;
    if (s->shm_img && s->shm_w == w && s->shm_h == h) return 1;
    destroy_shm(s);

    Visual *vis = DefaultVisual(s->dpy, s->screen);
    unsigned int depth = (unsigned int)DefaultDepth(s->dpy, s->screen);
    XImage *img = XShmCreateImage(s->dpy, vis, depth, ZPixmap, NULL, &s->shm_info, w, h);
    if (!img) {
        s->use_shm = 0;
        return 0;
    }
    size_t bytes = (size_t)img->bytes_per_line * (size_t)img->height;
    s->shm_info.shmid = shmget(IPC_PRIVATE, bytes, IPC_CREAT | 0600);
    if (s->shm_info.shmid < 0) {
        XDestroyImage(img);
        s->use_shm = 0;
        return 0;
    }
    s->shm_info.shmaddr = img->data = (char *)shmat(s->shm_info.shmid, NULL, 0);
    if (s->shm_info.shmaddr == (char *)-1) {
        shmctl(s->shm_info.shmid, IPC_RMID, NULL);
        XDestroyImage(img);
        s->use_shm = 0;
        return 0;
    }
    s->shm_info.readOnly = False;
    if (!XShmAttach(s->dpy, &s->shm_info)) {
        shmdt(s->shm_info.shmaddr);
        shmctl(s->shm_info.shmid, IPC_RMID, NULL);
        XDestroyImage(img);
        s->use_shm = 0;
        return 0;
    }
    XSync(s->dpy, False);
    /* Mark segment for immediate kernel reclamation on detach/exit */
    shmctl(s->shm_info.shmid, IPC_RMID, NULL);
    s->shm_img = img;
    s->shm_w = w;
    s->shm_h = h;
    return 1;
}

int la_x11_frame(void *handle, uint8_t *bgraOut, uint64_t capacity,
                 uint32_t *outW, uint32_t *outH, uint32_t *outStride, uint64_t *outPtsMs) {
    if (!handle || !bgraOut) return -1;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);

    LAX11Monitor mon = s->monitors[s->selected_monitor];
    uint32_t w = mon.width & ~1u;
    uint32_t h = mon.height & ~1u;
    if (w < 2 || h < 2 || capacity < (uint64_t)w * h * 4) {
        pthread_mutex_unlock(&s->lock);
        return -2;
    }

    XImage *img = NULL;
    int ownsImg = 0;
    if (ensure_shm_locked(s, w, h)) {
        if (XShmGetImage(s->dpy, s->root, s->shm_img, mon.x, mon.y, AllPlanes)) {
            img = s->shm_img;
        }
    }
    if (!img) {
        img = XGetImage(s->dpy, s->root, mon.x, mon.y, w, h, AllPlanes, ZPixmap);
        ownsImg = 1;
    }
    if (!img || !img->data) {
        if (img && ownsImg) XDestroyImage(img);
        pthread_mutex_unlock(&s->lock);
        return -3;
    }

    /* Fast sparse checksum for static desktop skip (32bpp only to avoid OOB on 16/24bpp visuals) */
    if (img->bits_per_pixel == 32) {
        uint64_t hash = 14695981039346656037ULL;
        for (uint32_t row = 0; row < h; row += 2) {
            const uint32_t *line = (const uint32_t *)(img->data + (size_t)row * (size_t)img->bytes_per_line);
            for (uint32_t col = 0; col < w; col += 8) {
                hash ^= (uint64_t)line[col];
                hash *= 1099511628211ULL;
            }
        }
        if (hash == s->last_hash && s->last_hash != 0) {
            if (ownsImg) XDestroyImage(img);
            pthread_mutex_unlock(&s->lock);
            return 0;
        }
        s->last_hash = hash;
    } else {
        s->last_hash = 0;
    }

    uint32_t dstStride = w * 4;
    for (uint32_t row = 0; row < h; row++) {
        const uint8_t *src = (const uint8_t *)img->data + (size_t)row * (size_t)img->bytes_per_line;
        uint8_t *dst = bgraOut + (size_t)row * dstStride;
        if (img->bits_per_pixel == 32) {
            memcpy(dst, src, dstStride);
            /* Ensure opaque alpha channel on 24-bit depth X11 visuals */
            for (uint32_t col = 0; col < w; col++) {
                dst[col * 4 + 3] = 0xFF;
            }
        } else {
            for (uint32_t col = 0; col < w; col++) {
                unsigned long px = XGetPixel(img, (int)col, (int)row);
                dst[col * 4 + 0] = (uint8_t)(px & 0xFF);
                dst[col * 4 + 1] = (uint8_t)((px >> 8) & 0xFF);
                dst[col * 4 + 2] = (uint8_t)((px >> 16) & 0xFF);
                dst[col * 4 + 3] = 0xFF;
            }
        }
    }
    if (ownsImg) XDestroyImage(img);

    *outW = w;
    *outH = h;
    *outStride = dstStride;
    *outPtsMs = now_ms_monotonic();
    pthread_mutex_unlock(&s->lock);
    return 1;
}

static void check_local_mouse_locked(LAX11Session *s) {
    Window rootRet, childRet;
    int rx = 0, ry = 0, wx = 0, wy = 0;
    unsigned int mask = 0;
    if (!XQueryPointer(s->dpy, s->root, &rootRet, &childRet, &rx, &ry, &wx, &wy, &mask)) {
        return;
    }
    if (s->last_root_x >= 0 && (rx != s->last_root_x || ry != s->last_root_y)) {
        /* Ignore pointer motion matching our own most recent XTest injection */
        int dx = rx - s->last_injected_x;
        int dy = ry - s->last_injected_y;
        if (s->last_injected_x < 0 || dx < -2 || dx > 2 || dy < -2 || dy > 2) {
            s->last_local_move_ms = now_ms_monotonic();
        }
    }
    s->last_root_x = rx;
    s->last_root_y = ry;
}

int la_x11_local_mouse_override_active(void *handle) {
    if (!handle) return 0;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);
    check_local_mouse_locked(s);
    uint64_t now = now_ms_monotonic();
    int active = (s->last_local_move_ms != 0 && now - s->last_local_move_ms < 500) ? 1 : 0;
    pthread_mutex_unlock(&s->lock);
    return active;
}

int la_x11_cursor(void *handle, uint32_t values[11], uint8_t *bgraPixels, uint32_t capacity) {
    if (!handle || !values) return 0;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);
    check_local_mouse_locked(s);

    LAX11Monitor mon = s->monitors[s->selected_monitor];
    XFixesCursorImage *cur = XFixesGetCursorImage(s->dpy);
    if (!cur || mon.width < 2 || mon.height < 2) {
        if (cur) XFree(cur);
        pthread_mutex_unlock(&s->lock);
        return 0;
    }

    int relX = cur->x - mon.x;
    int relY = cur->y - mon.y;
    values[0] = (relX >= 0 && relY >= 0 && (uint32_t)relX < mon.width && (uint32_t)relY < mon.height) ? 1 : 0;
    if (relX < 0) relX = 0;
    if (relY < 0) relY = 0;
    if ((uint32_t)relX >= mon.width) relX = (int)mon.width - 1;
    if ((uint32_t)relY >= mon.height) relY = (int)mon.height - 1;

    values[1] = (uint32_t)((uint64_t)relX * 65535ULL / (mon.width - 1));
    values[2] = (uint32_t)((uint64_t)relY * 65535ULL / (mon.height - 1));

    uint32_t w = cur->width, h = cur->height;
    if (!w || !h || w > 512 || h > 512 || !cur->pixels) {
        memset(values + 3, 0, 8 * sizeof(uint32_t));
        XFree(cur);
        pthread_mutex_unlock(&s->lock);
        return 1;
    }
    uint32_t iw = w, ih = h;
    if (iw > 96 || ih > 96) {
        if (w >= h) { iw = 96; ih = (uint32_t)((uint64_t)h * 96 / w); if (!ih) ih = 1; }
        else { ih = 96; iw = (uint32_t)((uint64_t)w * 96 / h); if (!iw) iw = 1; }
    }
    uint32_t needed = iw * ih * 4;
    if (!bgraPixels || capacity < needed) {
        XFree(cur);
        pthread_mutex_unlock(&s->lock);
        return -1;
    }

    for (uint32_t yy = 0; yy < ih; yy++) {
        for (uint32_t xx = 0; xx < iw; xx++) {
            unsigned long argb = cur->pixels[(size_t)(yy * h / ih) * w + (xx * w / iw)];
            unsigned a = (argb >> 24) & 0xFF;
            unsigned r = (argb >> 16) & 0xFF;
            unsigned g = (argb >> 8) & 0xFF;
            unsigned b = argb & 0xFF;
            if (a > 0 && a < 255) {
                r = (r * 255 + a / 2) / a; if (r > 255) r = 255;
                g = (g * 255 + a / 2) / a; if (g > 255) g = 255;
                b = (b * 255 + a / 2) / a; if (b > 255) b = 255;
            } else if (a == 0) {
                r = g = b = 0;
            }
            uint8_t *out = &bgraPixels[(yy * iw + xx) * 4];
            out[0] = (uint8_t)b;
            out[1] = (uint8_t)g;
            out[2] = (uint8_t)r;
            out[3] = (uint8_t)a;
        }
    }

    uint32_t hx = cur->xhot < w ? cur->xhot : w - 1;
    uint32_t hy = cur->yhot < h ? cur->yhot : h - 1;
    values[3] = w;
    values[4] = h;
    values[5] = hx;
    values[6] = hy;
    values[7] = iw;
    values[8] = ih;
    values[9] = (uint32_t)((uint64_t)hx * iw / w);
    values[10] = (uint32_t)((uint64_t)hy * ih / h);

    XFree(cur);
    pthread_mutex_unlock(&s->lock);
    return 1;
}

int la_x11_control_enable(void *handle, int enabled) {
    if (!handle) return -1;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);
    if (!enabled && s->remote_modifiers) {
        post_remote_modifiers(s, False);
        s->remote_modifiers = 0;
        XFlush(s->dpy);
    }
    s->control_enabled = enabled ? 1 : 0;
    pthread_mutex_unlock(&s->lock);
    return 0;
}

int la_x11_inject(void *handle, uint32_t kind, uint32_t action, uint32_t button,
                  uint32_t normX, uint32_t normY, int32_t wheel,
                  uint32_t page, uint32_t usage, uint32_t codepoint) {
    if (!handle) return -1;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);
    if (!s->control_enabled) {
        pthread_mutex_unlock(&s->lock);
        return -1;
    }

    LAX11Monitor mon = s->monitors[s->selected_monitor];
    int rc = 0;
    if (kind == 1) {
        int x = mon.x + (int)((uint64_t)normX * (mon.width > 1 ? mon.width - 1 : 0) / 65535ULL);
        int y = mon.y + (int)((uint64_t)normY * (mon.height > 1 ? mon.height - 1 : 0) / 65535ULL);
        s->last_injected_x = x;
        s->last_injected_y = y;
        XTestFakeMotionEvent(s->dpy, -1, x, y, CurrentTime);
        XFlush(s->dpy);
    } else if (kind == 2) {
        unsigned int xbtn = 1;
        switch (button) {
            case 1: xbtn = 1; break;
            case 2: xbtn = 3; break;
            case 3: xbtn = 2; break;
            case 4: xbtn = 8; break;
            case 5: xbtn = 9; break;
            default: rc = -1; break;
        }
        if (rc == 0) {
            XTestFakeButtonEvent(s->dpy, xbtn, action == 1 ? True : False, CurrentTime);
            XFlush(s->dpy);
        }
    } else if (kind == 3 && wheel != 0) {
        unsigned int xbtn = wheel > 0 ? 4 : 5;
        int steps = (wheel > 0 ? wheel : -wheel) / 120;
        if (steps < 1) steps = 1;
        if (steps > 10) steps = 10;
        for (int i = 0; i < steps; i++) {
            XTestFakeButtonEvent(s->dpy, xbtn, True, CurrentTime);
            XTestFakeButtonEvent(s->dpy, xbtn, False, CurrentTime);
        }
        XFlush(s->dpy);
    } else if (kind == 4 && page == 7 && usage < 256 && hid_evdev[usage]) {
        unsigned int xkc = (unsigned int)hid_evdev[usage] + 8u;
        XTestFakeKeyEvent(s->dpy, xkc, action == 1 ? True : False, CurrentTime);
        if (usage >= 0xe0 && usage <= 0xe7) {
            unsigned bit = 1u << (usage - 0xe0);
            if (action == 1) s->remote_modifiers |= bit;
            else s->remote_modifiers &= ~bit;
        }
        XFlush(s->dpy);
    } else if (kind == 5 && codepoint >= 0x20 && codepoint <= 0x10FFFF) {
        KeySym sym = codepoint <= 0xFF ? (KeySym)codepoint : (KeySym)(0x01000000UL | codepoint);
        // Lazarus can send text while its AltGr or Shift is still held.
        // Suspend only modifiers injected by this session during the text pair.
        post_remote_modifiers(s, False);
        KeyCode chord[2] = {0};
        KeyCode kc = text_keycode(s, sym, chord);
        if (kc) {
            for (int i = 0; i < 2; i++) {
                if (chord[i]) XTestFakeKeyEvent(s->dpy, chord[i], True, CurrentTime);
            }
            XTestFakeKeyEvent(s->dpy, kc, True, CurrentTime);
            XTestFakeKeyEvent(s->dpy, kc, False, CurrentTime);
            for (int i = 1; i >= 0; i--) {
                if (chord[i]) XTestFakeKeyEvent(s->dpy, chord[i], False, CurrentTime);
            }
        } else {
            rc = -1;
        }
        post_remote_modifiers(s, True);
        XFlush(s->dpy);
    } else {
        rc = -1;
    }

    pthread_mutex_unlock(&s->lock);
    return rc;
}

/* --- X11 Active Session Border & Floating Banner --- */

typedef struct { Display *dpy; int opcode; } LAX11Escape;

void *la_x11_escape_open(void) {
    pthread_once(&xinit_once, init_xlib_threads);
    Display *dpy = XOpenDisplay(NULL);
    if (!dpy) return NULL;
    int opcode, event, error, major = 2, minor = 1;
    if (!XQueryExtension(dpy, "XInputExtension", &opcode, &event, &error) ||
        XIQueryVersion(dpy, &major, &minor) != Success || (major == 2 && minor < 1)) {
        XCloseDisplay(dpy);
        return NULL;
    }
    unsigned char mask[XIMaskLen(XI_RawKeyPress)] = {0};
    XISetMask(mask, XI_RawKeyPress);
    XIEventMask selection = {XIAllMasterDevices, sizeof(mask), mask};
    if (XISelectEvents(dpy, DefaultRootWindow(dpy), &selection, 1) != Success) {
        XCloseDisplay(dpy);
        return NULL;
    }
    LAX11Escape *escape = malloc(sizeof(*escape));
    if (!escape) { XCloseDisplay(dpy); return NULL; }
    *escape = (LAX11Escape){dpy, opcode};
    XFlush(dpy);
    return escape;
}

int la_x11_escape_poll(void *handle) {
    LAX11Escape *escape = handle;
    Display *dpy = escape->dpy;
    int pressed = 0;
    while (XPending(dpy)) {
        XEvent event;
        XNextEvent(dpy, &event);
        XGenericEventCookie *cookie = &event.xcookie;
        if (event.type != GenericEvent || cookie->extension != escape->opcode ||
            cookie->evtype != XI_RawKeyPress || cookie->send_event || !XGetEventData(dpy, cookie)) continue;
        const XIRawEvent *key = cookie->data;
        if ((KeySym)XkbKeycodeToKeysym(dpy, key->detail, 0, 0) == XK_Escape) {
            int n = 0;
            XIDeviceInfo *devices = XIQueryDevice(dpy, key->sourceid, &n);
            // LetsAssist's XTest events come from the server's XTEST device.
            if (devices && n == 1 && devices[0].use == XISlaveKeyboard &&
                !strstr(devices[0].name, "XTEST")) pressed = 1;
            if (devices) XIFreeDeviceInfo(devices);
        }
        XFreeEventData(dpy, cookie);
    }
    return pressed;
}

void la_x11_escape_close(void *handle) {
    LAX11Escape *escape = handle;
    XCloseDisplay(escape->dpy);
    free(escape);
}

enum {
    BANNER_FONT_PIXELS = 13,
    BANNER_PADDING_X = 12,
    BANNER_PADDING_Y = 6
};

typedef struct {
    PangoLayout *layout;
    PangoRectangle text;
    int width;
    int height;
} LABannerCaption;

typedef struct {
    pthread_mutex_t lock;
    Display *dpy;
    int screen;
    Window root;
    Window edges[4];
    Window banner_win;
    cairo_surface_t *surface;
    LABannerCaption captions[2];
    int visible;
    int paused;
    int layout_w;
    int layout_h;
    int banner_w;
    int banner_h;
    XRectangle banner_rect;
    double background, opacity, ink, ink_opacity;
} LAX11Indicator;

static unsigned long alloc_rgb(Display *dpy, int screen, uint8_t r, uint8_t g, uint8_t b) {
    XColor c;
    c.red = (unsigned short)r * 257;
    c.green = (unsigned short)g * 257;
    c.blue = (unsigned short)b * 257;
    c.flags = DoRed | DoGreen | DoBlue;
    if (XAllocColor(dpy, DefaultColormap(dpy, screen), &c)) return c.pixel;
    return BlackPixel(dpy, screen);
}

static Window indicator_window(LAX11Indicator *ind, const char *title, unsigned long events, XVisualInfo *visual) {
    Display *dpy = ind->dpy;
    Window win;
    if (visual) {
        XSetWindowAttributes attrs = {.colormap = XCreateColormap(dpy, ind->root, visual->visual, AllocNone)};
        win = XCreateWindow(dpy, ind->root, 0, 0, 10, 10, 0, visual->depth, InputOutput,
            visual->visual, CWColormap | CWBackPixel | CWBorderPixel, &attrs);
    } else {
        win = XCreateSimpleWindow(dpy, ind->root, 0, 0, 10, 10, 0, 0, 0);
    }
    /* Managed toplevels are required for KWin's title/app-specific exclusion rules. */
    XClassHint class = {"LetsAssist", "org.letsassist.LetsAssist"};
    XWMHints hints = {.flags = InputHint, .input = False};
    XSetClassHint(dpy, win, &class);
    XSetWMHints(dpy, win, &hints);
    XStoreName(dpy, win, title);
    XSelectInput(dpy, win, events);
    XShapeCombineRectangles(dpy, win, ShapeInput, 0, 0, NULL, 0, ShapeSet, Unsorted);
    return win;
}

void *la_x11_indicator_open_passive(uint8_t background, uint8_t opacity, uint8_t ink, uint8_t ink_opacity) {
    pthread_once(&xinit_once, init_xlib_threads);
    Display *dpy = XOpenDisplay(NULL);
    if (!dpy) return NULL;
    int event, error;
    XVisualInfo visual;
    int screen = DefaultScreen(dpy);
    XRenderPictFormat *format;
    if (!XShapeQueryExtension(dpy, &event, &error) || !XMatchVisualInfo(dpy, screen, 32, TrueColor, &visual) ||
        !(format = XRenderFindVisualFormat(dpy, visual.visual)) || !format->direct.alphaMask) {
        XCloseDisplay(dpy);
        return NULL;
    }
    LAX11Indicator *ind = calloc(1, sizeof(*ind));
    if (!ind) {
        XCloseDisplay(dpy);
        return NULL;
    }
    pthread_mutex_init(&ind->lock, NULL);
    ind->dpy = dpy;
    ind->screen = screen;
    ind->root = RootWindow(dpy, ind->screen);
    ind->background = background / 255.; ind->opacity = opacity / 255.;
    ind->ink = ink / 255.; ind->ink_opacity = ink_opacity / 255.;
    static const char *titles[] = {"LetsAssist screen sharing border top", "LetsAssist screen sharing border bottom",
        "LetsAssist screen sharing border left", "LetsAssist screen sharing border right"};
    for (unsigned i=0;i<4;i++) {
        ind->edges[i] = indicator_window(ind, titles[i], 0, NULL);
    }
    ind->banner_win = indicator_window(ind, "LetsAssist Session Indicator", ExposureMask | StructureNotifyMask, &visual);
    ind->surface = cairo_xlib_surface_create_with_xrender_format(dpy, ind->banner_win, ScreenOfDisplay(dpy, screen), format, 10, 10);
    if (cairo_surface_status(ind->surface) != CAIRO_STATUS_SUCCESS) {
        la_x11_indicator_close(ind);
        return NULL;
    }
    PangoFontMap *font_map = pango_cairo_font_map_new();
    PangoContext *context = pango_font_map_create_context(font_map);
    PangoFontDescription *font = pango_font_description_from_string("Sans");
    pango_font_description_set_absolute_size(font, BANNER_FONT_PIXELS * PANGO_SCALE);
    pango_font_description_set_weight(font, PANGO_WEIGHT_BOLD);
    for (unsigned i = 0; i < 2; i++) {
        PangoLayout *layout = pango_layout_new(context);
        pango_layout_set_font_description(layout, font);
        pango_layout_set_wrap(layout, PANGO_WRAP_WORD_CHAR);
        pango_layout_set_alignment(layout, PANGO_ALIGN_CENTER);
        ind->captions[i].layout = layout;
    }
    pango_font_description_free(font);
    g_object_unref(context);
    g_object_unref(font_map);
    return ind;
}

static void measure_banner_caption(LABannerCaption *caption, const char *text, int max_width) {
    PangoLayout *layout = caption->layout;
    pango_layout_set_text(layout, text, -1);
    pango_layout_set_width(layout, -1);
    int width;
    pango_layout_get_pixel_size(layout, &width, NULL);
    if (width > max_width - 2 * BANNER_PADDING_X)
        pango_layout_set_width(layout, (max_width - 2 * BANNER_PADDING_X) * PANGO_SCALE);
    PangoRectangle ink, logical;
    pango_layout_get_pixel_extents(layout, &ink, &logical);
    caption->text.x = MIN(ink.x, logical.x);
    caption->text.y = MIN(ink.y, logical.y);
    caption->text.width = MAX(ink.x + ink.width, logical.x + logical.width) - caption->text.x;
    caption->text.height = MAX(ink.y + ink.height, logical.y + logical.height) - caption->text.y;
    caption->width = MIN(max_width, caption->text.width + 2 * BANNER_PADDING_X);
    caption->height = caption->text.height + 2 * BANNER_PADDING_Y;
}

int la_x11_indicator_measure(void *handle, int max_width, const char *active, const char *paused,
                             int *width, int *height) {
    if (!handle || max_width <= 2 * BANNER_PADDING_X || max_width > 32768) return -1;
    LAX11Indicator *ind = handle;
    pthread_mutex_lock(&ind->lock);
    measure_banner_caption(&ind->captions[0], active, max_width);
    measure_banner_caption(&ind->captions[1], paused, max_width);
    *width = ind->layout_w = MAX(ind->captions[0].width, ind->captions[1].width);
    *height = ind->layout_h = MAX(ind->captions[0].height, ind->captions[1].height);
    pthread_mutex_unlock(&ind->lock);
    return 0;
}

static void shape_banner_locked(LAX11Indicator *ind) {
    if (ind->banner_w <= 0 || ind->banner_h <= 0) return;
    const LABannerCaption *caption = &ind->captions[ind->paused];
    int width = MAX(1, (caption->width * ind->banner_w + ind->layout_w / 2) / ind->layout_w);
    int height = MAX(1, (caption->height * ind->banner_h + ind->layout_h / 2) / ind->layout_h);
    // KWin keeps the enclosing window fixed. Shape only the visible part.
    ind->banner_rect = (XRectangle){(ind->banner_w - width) / 2, 0, width, height};
    XShapeCombineRectangles(ind->dpy, ind->banner_win, ShapeBounding, 0, 0,
        &ind->banner_rect, 1, ShapeSet, Unsorted);
}

static void paint_banner_locked(LAX11Indicator *ind) {
    if (ind->banner_w <= 0 || ind->banner_h <= 0) return;
    const XRectangle *rect = &ind->banner_rect;
    const LABannerCaption *caption = &ind->captions[ind->paused];
    cairo_t *cr = cairo_create(ind->surface);
    cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
    cairo_set_source_rgba(cr, ind->background, ind->background, ind->background, ind->opacity);
    cairo_rectangle(cr, rect->x, rect->y, rect->width, rect->height);
    cairo_fill(cr);
    cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
    cairo_set_source_rgba(cr, ind->ink, ind->ink, ind->ink, ind->ink_opacity);
    cairo_translate(cr, rect->x, rect->y);
    cairo_scale(cr, (double)rect->width / caption->width, (double)rect->height / caption->height);
    cairo_move_to(cr, (caption->width - caption->text.width) / 2.0 - caption->text.x,
        (caption->height - caption->text.height) / 2.0 - caption->text.y);
    pango_cairo_show_layout(cr, caption->layout);
    cairo_destroy(cr);
    cairo_surface_flush(ind->surface);
}

int la_x11_indicator_show_state(void *handle, int paused) {
    if (!handle) return -1;
    LAX11Indicator *ind = handle;
    pthread_mutex_lock(&ind->lock);
    if (!ind->layout_w || !ind->layout_h) {
        pthread_mutex_unlock(&ind->lock);
        return -1;
    }
    ind->paused = paused != 0;
    unsigned long color = paused
        ? alloc_rgb(ind->dpy, ind->screen, 46, 125, 50)
        : alloc_rgb(ind->dpy, ind->screen, 229, 57, 53);
    for (unsigned i=0;i<4;i++) {
        XSetWindowBackground(ind->dpy, ind->edges[i], color);
        if (ind->visible) XClearWindow(ind->dpy, ind->edges[i]);
        else XMapWindow(ind->dpy, ind->edges[i]);
    }
    if (!ind->visible) {
        XMapWindow(ind->dpy, ind->banner_win);
        ind->visible = 1;
    }
    shape_banner_locked(ind);
    paint_banner_locked(ind);
    XFlush(ind->dpy);
    pthread_mutex_unlock(&ind->lock);
    return 0;
}

void la_x11_indicator_hide(void *handle) {
    if (!handle) return;
    LAX11Indicator *ind = handle;
    pthread_mutex_lock(&ind->lock);
    if (ind->visible) {
        XUnmapWindow(ind->dpy, ind->banner_win);
        for (unsigned i=0;i<4;i++) XUnmapWindow(ind->dpy, ind->edges[i]);
        XSync(ind->dpy, False);
        ind->visible = 0;
    }
    pthread_mutex_unlock(&ind->lock);
}

void la_x11_indicator_pump(void *handle) {
    if (!handle) return;
    LAX11Indicator *ind = handle;
    pthread_mutex_lock(&ind->lock);
    XEvent ev;
    while (XPending(ind->dpy) > 0) {
        XNextEvent(ind->dpy, &ev);
        if (!ind->visible) continue;
        if (ev.type == ConfigureNotify) {
            ind->banner_w = ev.xconfigure.width;
            ind->banner_h = ev.xconfigure.height;
            cairo_xlib_surface_set_size(ind->surface, ind->banner_w, ind->banner_h);
            shape_banner_locked(ind);
            paint_banner_locked(ind);
        } else if (ev.type == Expose) {
            paint_banner_locked(ind);
        }
    }
    XFlush(ind->dpy);
    pthread_mutex_unlock(&ind->lock);
}

void la_x11_indicator_close(void *handle) {
    if (!handle) return;
    LAX11Indicator *ind = handle;
    la_x11_indicator_hide(ind);
    pthread_mutex_lock(&ind->lock);
    for (unsigned i = 0; i < 2; i++) g_clear_object(&ind->captions[i].layout);
    cairo_surface_destroy(ind->surface);
    XCloseDisplay(ind->dpy);
    pthread_mutex_unlock(&ind->lock);
    pthread_mutex_destroy(&ind->lock);
    free(ind);
}

/* --- XRandR Display Mode Enumeration & Switching --- */

static int x11_output_matches_selected(const LAX11Session *s, const XRROutputInfo *oi, const XRRCrtcInfo *ci, int connectedIdx) {
    int wantIdx = (s->selected_monitor >= 0 && s->selected_monitor < s->monitor_count) ? s->selected_monitor : 0;
    if (s->monitor_count <= 0) {
        return connectedIdx == 0;
    }
    const LAX11Monitor *mon = &s->monitors[wantIdx];
    if (oi->name && oi->nameLen > 0 && mon->name[0] != '\0') {
        size_t mlen = strlen(mon->name);
        if ((size_t)oi->nameLen == mlen && memcmp(oi->name, mon->name, mlen) == 0) {
            return 1;
        }
    }
    if (ci && ci->x == mon->x && ci->y == mon->y && ci->width == mon->width && ci->height == mon->height) {
        return 1;
    }
    return connectedIdx == wantIdx;
}

int la_x11_list_modes(void *handle, LAX11DisplayMode *outModes, int maxModes) {
    if (!handle || !outModes || maxModes <= 0) return 0;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);

    int written = 0;
    XRRScreenResources *res = XRRGetScreenResourcesCurrent(s->dpy, s->root);
    if (res) {
        int connectedIdx = 0;
        for (int i = 0; i < res->noutput && written == 0; i++) {
            XRROutputInfo *oi = XRRGetOutputInfo(s->dpy, res, res->outputs[i]);
            if (!oi) continue;
            if (oi->connection == RR_Connected && oi->crtc != 0) {
                XRRCrtcInfo *ci = XRRGetCrtcInfo(s->dpy, res, oi->crtc);
                int match = x11_output_matches_selected(s, oi, ci, connectedIdx);
                connectedIdx++;
                if (match) {
                    RRMode curMode = ci ? ci->mode : 0;
                    for (int m = 0; m < oi->nmode && written < maxModes; m++) {
                        for (int rm = 0; rm < res->nmode; rm++) {
                            if (res->modes[rm].id == oi->modes[m]) {
                                uint32_t mw = res->modes[rm].width;
                                uint32_t mh = res->modes[rm].height;
                                if (mw < 640 || mh < 480) break;
                                int dup = 0;
                                for (int d = 0; d < written; d++) {
                                    if (outModes[d].width == mw && outModes[d].height == mh) {
                                        if (oi->modes[m] == curMode) outModes[d].is_current = 1;
                                        dup = 1;
                                        break;
                                    }
                                }
                                if (!dup) {
                                    outModes[written].width = mw;
                                    outModes[written].height = mh;
                                    outModes[written].is_current = (oi->modes[m] == curMode) ? 1 : 0;
                                    written++;
                                }
                                break;
                            }
                        }
                    }
                }
                if (ci) XRRFreeCrtcInfo(ci);
            }
            XRRFreeOutputInfo(oi);
        }
        XRRFreeScreenResources(res);
    }
    pthread_mutex_unlock(&s->lock);
    return written;
}

int la_x11_apply_mode(void *handle, uint32_t width, uint32_t height) {
    if (!handle) return -1;
    LAX11Session *s = (LAX11Session *)handle;
    pthread_mutex_lock(&s->lock);

    int rc = -1;
    XRRScreenResources *res = XRRGetScreenResourcesCurrent(s->dpy, s->root);
    if (res) {
        int connectedIdx = 0;
        for (int i = 0; i < res->noutput && rc != 0; i++) {
            XRROutputInfo *oi = XRRGetOutputInfo(s->dpy, res, res->outputs[i]);
            if (!oi) continue;
            if (oi->connection == RR_Connected && oi->crtc != 0) {
                XRRCrtcInfo *ci = XRRGetCrtcInfo(s->dpy, res, oi->crtc);
                int match = x11_output_matches_selected(s, oi, ci, connectedIdx);
                connectedIdx++;
                if (ci && match) {
                    RRMode best = 0;
                    for (int m = 0; m < oi->nmode; m++) {
                        for (int rm = 0; rm < res->nmode; rm++) {
                            if (res->modes[rm].id == oi->modes[m] &&
                                res->modes[rm].width == width &&
                                res->modes[rm].height == height) {
                                best = oi->modes[m];
                                break;
                            }
                        }
                        if (best) break;
                    }
                    if (best) {
                        if (XRRSetCrtcConfig(s->dpy, res, oi->crtc, CurrentTime,
                                             ci->x, ci->y, best, ci->rotation,
                                             ci->outputs, ci->noutput) == RRSetConfigSuccess) {
                            XFlush(s->dpy);
                            refresh_monitors_locked(s);
                            destroy_shm(s);
                            rc = 0;
                        }
                    }
                }
                if (ci) XRRFreeCrtcInfo(ci);
            }
            XRRFreeOutputInfo(oi);
        }
        XRRFreeScreenResources(res);
    }
    pthread_mutex_unlock(&s->lock);
    return rc;
}
