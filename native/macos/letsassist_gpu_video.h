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
int la_mac_gpu_video_destroy(void *);
#endif
