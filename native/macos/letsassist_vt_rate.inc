#include <math.h>
/* Compiled INSIDE the pinned FFmpeg backend; only public opaque operations are
 * exported. Rate changes run on the encoder owner, statistics also lock the
 * callback queue. AverageBitRate is verified by readback; partial setter failure
 * invalidates the accepted rate and requires the caller's existing reopen. */
static int la_vt_valid(AVCodecContext *avctx)
{
    return avctx && avctx->codec && avctx->priv_data &&
        (!strcmp(avctx->codec->name, "h264_videotoolbox") ||
         !strcmp(avctx->codec->name, "hevc_videotoolbox"));
}

int av_letsassist_vt_set_rate(AVCodecContext *avctx, uint32_t bitrate)
{
    VTEncContext *v;
    CFNumberRef number = NULL;
    CFTypeRef observed = NULL;
    OSStatus status = noErr;
    const char *operation = "allocate rate";
    int64_t rate = bitrate, readback = 0;
    int supported;
    if (!la_vt_valid(avctx) || bitrate < 50000 || bitrate > 100000000)
        return AVERROR(EINVAL);
    v = avctx->priv_data;
    if (!v->session || v->constant_bit_rate) return AVERROR(ENOSYS);
    supported = v->supported_props &&
        CFDictionaryContainsKey(v->supported_props, kVTCompressionPropertyKey_DataRateLimits);
    v->la_stats.requested_bps = bitrate;
    v->la_stats.accepted_bps = v->la_stats.limit_bps = 0;
    v->la_stats.limit_supported = supported;
    number = CFNumberCreate(NULL, kCFNumberSInt64Type, &rate);
    if (!number) { status = memFullErr; goto end; }
#if defined(LETSASSIST_VT_RATE_FIXTURE)
    if (v->la_fault == 1) { status = kVTPropertyNotSupportedErr; goto end; }
#endif
    operation = "set AverageBitRate";
    status = VTSessionSetProperty(v->session, kVTCompressionPropertyKey_AverageBitRate, number);
    if (status) goto end;
    operation = "read AverageBitRate";
    status = VTSessionCopyProperty(v->session, kVTCompressionPropertyKey_AverageBitRate,
                                  NULL, &observed);
    if (status || !observed || CFGetTypeID(observed) != CFNumberGetTypeID() ||
        !CFNumberGetValue(observed, kCFNumberSInt64Type, &readback) || readback != rate) {
        if (!status) status = kVTPropertyNotSupportedErr;
        goto end;
    }
    CFRelease(observed); observed = NULL;
    /* No native DataRateLimits setter: retain the validated Surface path.
     * The shared controller owns adaptive rate and transport backpressure. */
    v->la_stats.accepted_bps = bitrate;
    avctx->bit_rate = bitrate;
end:
    if (observed) CFRelease(observed);
    if (number) CFRelease(number);
    if (status) {
        v->la_stats.accepted_bps = v->la_stats.limit_bps = 0;
        v->la_stats.rate_failures++;
        av_log(avctx, AV_LOG_WARNING,
            "LetsAssist VT rate rejected: requested=%u operation=%s status=%d (readback=%"PRId64"); accepted=0; reopen required\n",
            bitrate, operation, (int)status, readback);
        return AVERROR_EXTERNAL;
    }
    av_log(avctx, AV_LOG_INFO,
        "LetsAssist VT rate verified: requested=%u accepted=%"PRIu64" limit=%"PRIu64" (supported=%d)\n",
        bitrate, v->la_stats.accepted_bps, v->la_stats.limit_bps, supported);
    return 0;
}

int av_letsassist_vt_statistics(AVCodecContext *avctx, LAVTEncoderStatistics *out, uint32_t size)
{
    VTEncContext *v;
    if (!la_vt_valid(avctx) || !out || size != sizeof(*out)) return AVERROR(EINVAL);
    v = avctx->priv_data;
    pthread_mutex_lock(&v->lock);
    *out = v->la_stats;
    out->nodes_allocated = __atomic_load_n(&v->la_nodes_allocated, __ATOMIC_RELAXED);
    out->nodes_freed = __atomic_load_n(&v->la_nodes_freed, __ATOMIC_RELAXED);
    out->pending = v->frame_ct_in > v->frame_ct_out ? v->frame_ct_in - v->frame_ct_out : 0;
    pthread_mutex_unlock(&v->lock);
    return 0;
}
int av_letsassist_vt_timing(AVCodecContext *avctx, LAVTEncoderTiming *out, uint32_t size)
{
    if (!la_vt_valid(avctx) || !out || size != sizeof(*out)) return AVERROR(EINVAL);
    VTEncContext *v = avctx->priv_data;
    pthread_mutex_lock(&v->lock); *out = v->la_timing; pthread_mutex_unlock(&v->lock);
    return 0;
}
#if defined(LETSASSIST_VT_RATE_FIXTURE)
/* Only the local fault-injection library contains this symbol. */
int av_letsassist_vt_test_fault(AVCodecContext *avctx, int fault);
int av_letsassist_vt_test_fault(AVCodecContext *avctx, int fault)
{
    if (!la_vt_valid(avctx)) return AVERROR(EINVAL);
    VTEncContext *v = avctx->priv_data;
    pthread_mutex_lock(&v->lock); v->la_fault = fault; pthread_mutex_unlock(&v->lock);
    return 0;
}
#endif

/* The callback only posts the owner event under the queue lock. Unregistering
 * obtains the same lock, so the event/context can subsequently be destroyed. */
int av_letsassist_vt_output_notify(AVCodecContext *avctx, LAVTOutputReady ready, void *context)
{
    if (!la_vt_valid(avctx)) return AVERROR(EINVAL);
    VTEncContext *v = avctx->priv_data;
    pthread_mutex_lock(&v->lock);
    v->la_notify = ready; v->la_notify_context = context;
    if (ready && (v->q_head || v->async_error)) ready(context);
    pthread_mutex_unlock(&v->lock);
    return 0;
}
int av_letsassist_vt_output_trace(AVCodecContext *avctx, int64_t pts, LAVTOutputTrace *out, uint32_t size)
{
    if (!la_vt_valid(avctx) || !out || size != sizeof(*out)) return AVERROR(EINVAL);
    VTEncContext *v = avctx->priv_data; int result = AVERROR(EAGAIN);
    pthread_mutex_lock(&v->lock);
    for (unsigned i = 0; i < 128; i++)
        if (v->la_trace[i].sequence && v->la_trace[i].pts == pts) {
            *out = v->la_trace[i]; result = 0; break;
        }
    pthread_mutex_unlock(&v->lock);
    return result;
}
/* Reuse FFmpeg's own conversion, timestamps, SEI and ownership rules. Always
 * service avcodec_receive_packet first (its older buffered packet precedes
 * this native queue). Receiving never signals EOS or completes native frames. */
int av_letsassist_vt_receive_pending(AVCodecContext *avctx, AVPacket *pkt)
{
    if (!la_vt_valid(avctx) || !pkt) return AVERROR(EINVAL);
    VTEncContext *v = avctx->priv_data;
    CMSampleBufferRef buf = NULL; ExtraSEI sei = {0}; int status;
    if (v->flushing || v->has_b_frames || v->dts_delta < 0)
        return AVERROR(EAGAIN);
    av_packet_unref(pkt);
    status = vtenc_q_pop(v, false, &buf, &sei);
    if (status || !buf) return status ? status : AVERROR(EAGAIN);
    status = vtenc_cm_to_avpacket(avctx, buf, pkt, sei.data ? &sei : NULL);
    av_free(sei.data); CFRelease(buf);
    if (status) av_packet_unref(pkt);
    return status;
}

int av_letsassist_vt_live_output(AVCodecContext *avctx, LAVTLiveOutputStatistics *out, uint32_t size)
{
    if (!la_vt_valid(avctx) || !out || size != sizeof(*out)) return AVERROR(EINVAL);
    VTEncContext *v = avctx->priv_data;
    pthread_mutex_lock(&v->lock); *out = v->la_live; pthread_mutex_unlock(&v->lock);
    return 0;
}

int av_letsassist_vt_complete_pending(AVCodecContext *avctx, int64_t until_pts)
{
    if (!la_vt_valid(avctx) || avctx->codec_id != AV_CODEC_ID_HEVC ||
        until_pts == AV_NOPTS_VALUE || avctx->time_base.num <= 0 ||
        avctx->time_base.den <= 0 || until_pts < 0 ||
        until_pts > INT64_MAX / avctx->time_base.num) return AVERROR(EINVAL);
    VTEncContext *v = avctx->priv_data;
    if (!v->session || v->flushing || v->has_b_frames) return AVERROR(EINVAL);
    pthread_mutex_lock(&v->lock);
    int async_error = v->async_error;
    uint64_t before = v->la_timing.callbacks;
    uint64_t waiting = v->la_timing.submissions > before ? v->la_timing.submissions - before : 0;
    pthread_mutex_unlock(&v->lock);
    if (async_error) return async_error;
    if (!waiting) return 0; /* Ready packets are not native work in flight. */
    /* Callback takes v->lock and posts the owner event. Never hold that lock
     * while Apple's synchronous completion waits for those callbacks. */
    int64_t started = av_gettime_relative();
    OSStatus status = VTCompressionSessionCompleteFrames(v->session,
        CMTimeMake(until_pts * avctx->time_base.num, avctx->time_base.den));
    uint64_t elapsed = av_gettime_relative() - started;
    pthread_mutex_lock(&v->lock);
    v->la_live.idle_completions++; v->la_live.idle_us += elapsed;
    if (elapsed > v->la_live.idle_max_us) v->la_live.idle_max_us = elapsed;
    if (status) v->la_live.idle_errors++;
    v->la_live.idle_completed_pictures += v->la_timing.callbacks - before;
    async_error = v->async_error;
    pthread_mutex_unlock(&v->lock);
    if (status) {
        av_log(avctx, AV_LOG_ERROR, "LetsAssist live HEVC completion failed: %d\n", (int)status);
        return AVERROR_EXTERNAL;
    }
    return async_error ? async_error : 1;
}
