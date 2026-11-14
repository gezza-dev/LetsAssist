#ifndef LA_CAPTURE_SURFACE_H
#define LA_CAPTURE_SURFACE_H
#include <stdint.h>
typedef void (*LACaptureNotify)(void *context);
/* Independent, consume-on-read diagnostics. Never used for admission/pacing.
 * Gaps include idle periods; the final bin (>250 ms) is not a loss counter. */
typedef struct {
    uint64_t count,total_us,max_us,bins[8];
} LACaptureTiming;
typedef struct {
    uint64_t elapsed_us,capture_id,callbacks,complete,idle,other,invalid,
        size_rejected,no_image,replaced,acquired,empty,errors,notifications,
        configuration_changes,pts_invalid,pts_nonmonotonic,
        display_invalid,display_nonmonotonic;
    LACaptureTiming arrival_gap,pts_gap,display_gap,display_lag,
        acquire_gap,latest_age,acquire_cost;
    uint64_t last_arrival_us,last_pts_us,last_display_us;
    /* Observation only: PTS clock domain is not assumed to match host time. */
    int64_t pts_host_offset_us,pts_display_offset_us;
    uint32_t source_width,source_height,target_width,target_height,fps,queue_depth;
    double scale_factor,content_scale;
} LACaptureDiagnostics;
/* Capacity check precedes any write/reset. Retains geometry and last timestamps. */
int la_capture_diagnostics(void *handle,LACaptureDiagnostics *out,uint32_t capacity);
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
