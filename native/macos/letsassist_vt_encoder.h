/* Private, versioned extension of the pinned FFmpeg VideoToolbox backend.
 * Do not reinterpret FFmpeg's private context in the application shim. */
#ifndef LETSASSIST_VT_ENCODER_H
#define LETSASSIST_VT_ENCODER_H
#include <stdint.h>
struct AVCodecContext;
typedef struct {
    uint64_t callbacks, dropped, null_samples, callback_errors;
    uint64_t nodes_allocated, nodes_freed, pending;
    uint64_t requested_bps, accepted_bps, limit_bps, rate_failures, limit_supported;
} LAVTEncoderStatistics;
int av_letsassist_vt_set_rate(struct AVCodecContext *, uint32_t);
int av_letsassist_vt_statistics(struct AVCodecContext *, LAVTEncoderStatistics *, uint32_t);
/* Separate private POD: the existing 96-byte statistics ABI remains unchanged. */
typedef struct {
    uint64_t submissions, submit_us, submit_max_us;
    uint64_t callbacks, callback_us, callback_max_us;
} LAVTEncoderTiming;
int av_letsassist_vt_timing(struct AVCodecContext *, LAVTEncoderTiming *, uint32_t);
struct AVPacket;
typedef void (*LAVTOutputReady)(void *);
typedef struct {
    uint64_t sequence, submitted_us, ready_us, extracted_us, received_us;
    int64_t pts;
} LAVTOutputTrace;
int av_letsassist_vt_output_notify(struct AVCodecContext *, LAVTOutputReady, void *);
int av_letsassist_vt_output_trace(struct AVCodecContext *, int64_t, LAVTOutputTrace *, uint32_t);
int av_letsassist_vt_receive_pending(struct AVCodecContext *, struct AVPacket *);
/* Separate ABI; complete live HEVC only, never EOS/FFmpeg flushing. Owner only. */
typedef struct {
    uint64_t low_latency_requested, low_latency_created;
    uint64_t idle_completions, idle_us, idle_max_us, idle_errors, idle_completed_pictures;
} LAVTLiveOutputStatistics;
int av_letsassist_vt_complete_pending(struct AVCodecContext *, int64_t until_pts);
int av_letsassist_vt_live_output(struct AVCodecContext *, LAVTLiveOutputStatistics *, uint32_t);
#endif
