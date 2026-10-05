/* ScreenCaptureKit dimensions are pixels; input remains in Quartz points. */
#ifndef LETSASSIST_DISPLAY_H
#define LETSASSIST_DISPLAY_H
#include <CoreGraphics/CoreGraphics.h>
static inline void la_display_pixel_size(CGDirectDisplayID display, uint32_t *w, uint32_t *h) {
    CGDisplayModeRef mode=CGDisplayCopyDisplayMode(display);
    *w=(uint32_t)(mode?CGDisplayModeGetPixelWidth(mode):CGDisplayPixelsWide(display));
    *h=(uint32_t)(mode?CGDisplayModeGetPixelHeight(mode):CGDisplayPixelsHigh(display));
    if(mode)CGDisplayModeRelease(mode);
}
#endif
