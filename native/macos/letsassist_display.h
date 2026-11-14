/* ScreenCaptureKit dimensions are pixels; input remains in Quartz points. */
#ifndef LETSASSIST_DISPLAY_H
#define LETSASSIST_DISPLAY_H
#include <CoreGraphics/CoreGraphics.h>
static inline void la_display_pixel_size(CGDirectDisplayID display, uint32_t *w, uint32_t *h) {
    CGDisplayModeRef mode=CGDisplayCopyDisplayMode(display);
    uint32_t pw=(uint32_t)(mode?CGDisplayModeGetPixelWidth(mode):CGDisplayPixelsWide(display));
    uint32_t ph=(uint32_t)(mode?CGDisplayModeGetPixelHeight(mode):CGDisplayPixelsHigh(display));
    if(w)*w=pw;
    if(h)*h=ph;
    if(mode)CGDisplayModeRelease(mode);
}
#endif
