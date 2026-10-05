#ifndef LA_CAPTURE_SURFACE_H
#define LA_CAPTURE_SURFACE_H
#include <stdint.h>
typedef void (*LACaptureNotify)(void *context);
int la_capture_open_surface(uint32_t display,uint32_t fps,int cursor,
    uint32_t excluded,uint32_t maxWidth,uint32_t maxHeight,void **out,
    char *error,uint32_t capacity);
int la_capture_surface_notify(void *handle,LACaptureNotify callback,void *context);
int la_capture_surface_size(void *handle,uint32_t maxWidth,uint32_t maxHeight,
    char *error,uint32_t capacity);
/* Success transfers one retained CVPixelBuffer; 1 means no new Complete.
   Caller releases with la_capture_surface_release, even after capture close. */
int la_capture_surface_acquire(void *handle,void **buffer,uint32_t *width,
    uint32_t *height,uint64_t *timestamp,uint32_t *idle,char *error,uint32_t capacity);
void la_capture_surface_release(void *buffer);
int la_capture_surface_bgra(void *buffer,void *pixels,uint64_t bytes,
    uint32_t stride,char *error,uint32_t capacity);
static inline void la_capture_target_size(uint32_t *w,uint32_t *h,
    uint32_t maxWidth,uint32_t maxHeight) {
    if(*w>maxWidth){*h=(uint32_t)((uint64_t)*h*maxWidth/(*w));*w=maxWidth;}
    if(*h>maxHeight){*w=(uint32_t)((uint64_t)*w*maxHeight/(*h));*h=maxHeight;}
    *w=(*w&~1u);*h=(*h&~1u);
}
#endif
