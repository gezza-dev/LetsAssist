#ifndef LETSASSIST_X11_H
#define LETSASSIST_X11_H

#include <stdint.h>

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
} LAX11Monitor;

typedef struct {
    uint32_t width;
    uint32_t height;
    int32_t is_current;
} LAX11DisplayMode;

int la_x11_available(void);
void *la_x11_open(void);
void la_x11_close(void *handle);

int la_x11_monitors(void *handle, LAX11Monitor *out, int maxMonitors);
int la_x11_select_monitor(void *handle, int index);

/* Returns: 1 = new frame written to bgraOut, 0 = unchanged desktop, <0 = error */
int la_x11_frame(void *handle, uint8_t *bgraOut, uint64_t capacity,
                 uint32_t *outW, uint32_t *outH, uint32_t *outStride, uint64_t *outPtsMs);

/* values[0]=visible, [1]=normX, [2]=normY, [3]=w, [4]=h, [5]=hx, [6]=hy, [7]=iw, [8]=ih, [9]=ihx, [10]=ihy */
int la_x11_cursor(void *handle, uint32_t values[11], uint8_t *bgraPixels, uint32_t capacity);

int la_x11_control_enable(void *handle, int enabled);
int la_x11_inject(void *handle, uint32_t kind, uint32_t action, uint32_t button,
                  uint32_t normX, uint32_t normY, int32_t wheel,
                  uint32_t page, uint32_t usage, uint32_t codepoint);
int la_x11_local_mouse_override_active(void *handle);

/* XShape click-through perimeter border and Pango-rendered passive banner. */
void *la_x11_escape_open(void);
int la_x11_escape_poll(void *handle);
void la_x11_escape_close(void *handle);
void *la_x11_indicator_open_passive(uint8_t background, uint8_t opacity, uint8_t ink, uint8_t ink_opacity);
int la_x11_indicator_measure(void *ind, int max_width, const char *active, const char *paused, int *width, int *height);
int la_x11_indicator_show_state(void *ind, int paused);
void la_x11_indicator_hide(void *ind);
void la_x11_indicator_pump(void *ind);
void la_x11_indicator_close(void *ind);

/* XRandR display mode switching */
int la_x11_list_modes(void *handle, LAX11DisplayMode *outModes, int maxModes);
int la_x11_apply_mode(void *handle, uint32_t width, uint32_t height);

#ifdef __cplusplus
}
#endif

#endif
