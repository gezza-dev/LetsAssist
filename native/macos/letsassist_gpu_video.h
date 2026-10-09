/* Optional native GPU viewer ABI; no FFmpeg/AppKit layout crosses into Pascal. */
#ifndef LETSASSIST_GPU_VIDEO_H
#define LETSASSIST_GPU_VIDEO_H
#include <stdint.h>
typedef struct {
    uint64_t submitted, replaced, enqueued, completed, presented, skipped;
    uint64_t last_queue_ms, max_queue_ms, last_present_interval_us, max_present_interval_us;
    uint64_t gpu_total_us, max_gpu_us;
    uint32_t active, failed, pending, in_flight;
} LAGpuVideoStats;
/* Optional, consume-on-read diagnostic window. Does not feed session pressure.
 * Keep the original stats ABI above intact for existing native callers. */
typedef struct {
    uint64_t elapsed_us, mailbox_replaced, drawable_unavailable, zero_time, shown;
    uint64_t render_started, geometry_changes, visibility_changes, source_changes, layout_calls;
    uint64_t render_wait_total_us, render_wait_max_us, drawable_wait_total_us, drawable_wait_max_us;
    uint64_t present_delay_total_us, present_delay_max_us;
    uint64_t interval_count, interval_total_us, interval_max_us, interval_bins[8];
    double view_x, view_y, view_width, view_height, contents_scale;
    double drawable_width, drawable_height, source_width, source_height;
    double texture_width, texture_height, scale_x, scale_y;
    uint32_t visible, reserved;
} LAGpuVideoDiagnostics;
int la_mac_video_receive_surface(void *,void **,uint8_t **,uint32_t *,uint32_t *,uint32_t *,int64_t *,uint32_t *);
void *la_mac_video_surface_buffer(void *);
int la_mac_video_surface_materialize(void *,uint8_t **,uint32_t *);
void la_mac_video_surface_release(void *);
/* -1 unknown, 0 software, 1 confirmed hardware; a VT surface alone is not evidence. */
int la_mac_video_decoder_hardware(void *);
void *la_mac_gpu_video_create(void *host_view,char *error,uint32_t capacity);
void la_mac_gpu_video_layout(void *,double,double,double,double,uint32_t);
int la_mac_gpu_video_submit(void *,void *pixel_buffer);
void la_mac_gpu_video_reset(void *);
void la_mac_gpu_video_stats(void *,LAGpuVideoStats *);
int la_mac_gpu_video_diagnostics(void *,LAGpuVideoDiagnostics *,uint32_t capacity);
int la_mac_gpu_video_destroy(void *);
#endif
