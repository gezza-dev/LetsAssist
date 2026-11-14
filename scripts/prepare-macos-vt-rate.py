#!/usr/bin/env python3
"""Exact-anchor, idempotent adaptation of pinned FFmpeg 9.0.2 VideoToolbox.
Reject unknown cache edits; --restore recovers only the verified original.
"""
import argparse, hashlib, json
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('source',type=Path);p.add_argument('--restore',action='store_true');a=p.parse_args()
root=Path(__file__).resolve().parent.parent
source=a.source;target=source/'libavcodec/videotoolboxenc.c'
meta=source/'.letsassist-vt-rate.json';base=source/'.letsassist-vt-rate-base.c'
def sha(data):return hashlib.sha256(data.encode()).hexdigest()
old=target.read_text()
if meta.exists():
    m=json.loads(meta.read_text())
    if sha(old)!=m['patched'] or sha(base.read_text())!=m['base']:
        raise SystemExit('Unexpected edits in patched FFmpeg VT cache; review before rebuilding')
    old=base.read_text()
if a.restore:
    if meta.exists():target.write_text(old);meta.unlink();base.unlink()
    raise SystemExit(0)
if 'last_bit_rate' in old or 'la_stats' in old:raise SystemExit('Unknown pre-existing rate adaptation')
# Version check uses the actual headers, not an enclosing repository tag.
version=(source/'libavcodec/version_major.h').read_text()
if 'LIBAVCODEC_VERSION_MAJOR  63' not in version:
    raise SystemExit('Review unpinned FFmpeg API before applying VT adaptation')
if sha(old) != '60f43ca0c482473420d53dde58d386c29a2a3c4595bd62f3f4c7714c72a38e5a':
    raise SystemExit('Unexpected FFmpeg 9.0.2 VideoToolbox source')
new=old
def replace(before,after,count=1):
    global new
    if new.count(before)!=count:raise SystemExit('Review VT anchor: '+before[:90])
    new=new.replace(before,after)
replace('typedef struct BufNode {','''typedef struct BufNode {
    struct VTEncContext *la_owner;
    int64_t la_submitted_us;
''')
replace('} VTEncContext;', '''    LAVTEncoderStatistics la_stats;
    uint64_t la_nodes_allocated, la_nodes_freed;
    LAVTEncoderTiming la_timing;
    LAVTLiveOutputStatistics la_live;

#if defined(LETSASSIST_VT_RATE_FIXTURE)
    int la_fault;
#endif
} VTEncContext;''')
replace('    av_free(info);','''    if (info->la_owner)
        __atomic_fetch_add(&info->la_owner->la_nodes_freed, 1, __ATOMIC_RELAXED);
    av_free(info);''')
# Locks already exist before any extradata probe/session callback is submitted.
replace('    if (!node)\n        return AVERROR(ENOMEM);', '''    if (!node)
        return AVERROR(ENOMEM);
    node->la_owner = vtctx;
    __atomic_fetch_add(&vtctx->la_nodes_allocated, 1, __ATOMIC_RELAXED);''',2)
replace('    av_buffer_unref(&info->frame_buf);\n    if (vtctx->async_error)', '''    pthread_mutex_lock(&vtctx->lock);
    vtctx->la_stats.callbacks++;
    if (info->la_submitted_us) {
        uint64_t elapsed = av_gettime_relative() - info->la_submitted_us;
        vtctx->la_timing.callbacks++;
        vtctx->la_timing.callback_us += elapsed;
        if (elapsed > vtctx->la_timing.callback_max_us) vtctx->la_timing.callback_max_us = elapsed;
    }

#if defined(LETSASSIST_VT_RATE_FIXTURE)
    if (vtctx->la_fault == 3 || vtctx->la_fault == 4) {
        sample_buffer = NULL;
        if (vtctx->la_fault == 3) flags |= kVTEncodeInfo_FrameDropped;
        vtctx->la_fault = 0;
    }
    if (vtctx->la_fault == 5) {status = kVTVideoEncoderMalfunctionErr; vtctx->la_fault = 0;}
#endif
    if (flags & kVTEncodeInfo_FrameDropped) vtctx->la_stats.dropped++;
    if (!sample_buffer) vtctx->la_stats.null_samples++;
    if (status) vtctx->la_stats.callback_errors++;
    int async_error = vtctx->async_error;
    if (async_error || status || !sample_buffer || (flags & kVTEncodeInfo_FrameDropped)) {
        vtctx->frame_ct_out++;
        if (vtctx->la_notify) vtctx->la_notify(vtctx->la_notify_context);

        pthread_cond_broadcast(&vtctx->cv_sample_sent);
    }
    pthread_mutex_unlock(&vtctx->lock);
    av_buffer_unref(&info->frame_buf);
    if (async_error)''')
replace('    if (!sample_buffer) {\n        return;\n    }', '''    if (!sample_buffer || (flags & kVTEncodeInfo_FrameDropped)) {
        /* A NULL sample still finishes a submitted picture. Release the node,
         * frame and SEI and let drain terminate without waiting for a packet. */
        vtenc_free_buf_node(info);
        return;
    }''')
replace('            vtenc_free_buf_node(info);\n            set_async_error(vtctx, set_status);', '''            pthread_mutex_lock(&vtctx->lock);
            vtctx->frame_ct_out++;
            pthread_mutex_unlock(&vtctx->lock);
            vtenc_free_buf_node(info);
            set_async_error(vtctx, set_status);''')
replace('    vtctx->async_error = err;', '    vtctx->async_error = err;\n    pthread_cond_broadcast(&vtctx->cv_sample_sent);')
replace('        vtenc_free_buf_node(info);\n        info = next;', '        vtctx->frame_ct_out++;\n        vtenc_free_buf_node(info);\n        info = next;')
# Older 7.x also needs the existing 8.x teardown fix before queue destruction.
if 'VTCompressionSessionInvalidate(vtctx->session);' not in new:
    replace('        CFRelease(vtctx->session);','        VTCompressionSessionInvalidate(vtctx->session);\n        CFRelease(vtctx->session);',2)
    replace('''    clear_frame_queue(vtctx);
    pthread_cond_destroy(&vtctx->cv_sample_sent);
    pthread_mutex_destroy(&vtctx->lock);

    vtenc_reset(vtctx);''','''    vtenc_reset(vtctx);
    clear_frame_queue(vtctx);
    pthread_cond_destroy(&vtctx->cv_sample_sent);
    pthread_mutex_destroy(&vtctx->lock);''')
# Measure submissions separately from the extradata probe.
replace('    status = VTCompressionSessionEncodeFrame(\n', '''    int64_t la_submit_start = av_gettime_relative();
    node->la_submitted_us = la_submit_start;

    status = VTCompressionSessionEncodeFrame(
''')
replace('''        NULL
    );

    if (status) {''', '''        NULL
    );
    uint64_t la_submit_elapsed = av_gettime_relative() - la_submit_start;
    pthread_mutex_lock(&vtctx->lock);
    vtctx->la_timing.submissions++;
    vtctx->la_timing.submit_us += la_submit_elapsed;
    if (la_submit_elapsed > vtctx->la_timing.submit_max_us) vtctx->la_timing.submit_max_us = la_submit_elapsed;
    pthread_mutex_unlock(&vtctx->lock);

    if (status) {''')
# Public clients setting AVCodecContext.bit_rate also get the same verified path.
send_call = '        status = vtenc_send_frame(avctx, vtctx, frame);' if '        status = vtenc_send_frame(avctx, vtctx, frame);' in new else '        status = vtenc_send_frame(avctx, frame);'
replace(send_call, '''        if (!vtctx->constant_bit_rate && avctx->bit_rate > 0 &&
            vtctx->la_stats.accepted_bps != avctx->bit_rate) {
            status = av_letsassist_vt_set_rate(avctx, avctx->bit_rate);
            if (status < 0) goto end_nopkt;
        }
''' + send_call)
# Callback notification preserves the backend queue ownership.
replace('    struct VTEncContext *la_owner;', """    struct VTEncContext *la_owner;
    int64_t la_pts, la_ready_us;
""")
replace('    LAVTEncoderStatistics la_stats;', """    LAVTOutputReady la_notify;
    void *la_notify_context;
    LAVTOutputTrace la_trace[128];
    uint64_t la_trace_count;

    LAVTEncoderStatistics la_stats;""")
replace('    vtctx->async_error = err;', """    vtctx->async_error = err;
    if (vtctx->la_notify) vtctx->la_notify(vtctx->la_notify_context);
""")
replace('    vtctx->q_tail = info;\n', """    vtctx->q_tail = info;
    info->la_ready_us = av_gettime_relative();
    if (vtctx->la_notify) vtctx->la_notify(vtctx->la_notify_context);

""")
replace('    info = vtctx->q_head;\n    vtctx->q_head = vtctx->q_head->next;', """    info = vtctx->q_head;
    if (info->la_submitted_us) {
        uint64_t seq = ++vtctx->la_trace_count;
        vtctx->la_trace[seq % 128] = (LAVTOutputTrace) {
            seq, info->la_submitted_us, info->la_ready_us,
            av_gettime_relative(), 0, info->la_pts
        };
    }

    vtctx->q_head = vtctx->q_head->next;""")
replace('    node->la_submitted_us = la_submit_start;', """    node->la_submitted_us = la_submit_start;
    node->la_pts = frame->pts;
""")
# Select Apple's low-latency HEVC encoder on ARM only. Intel retains its
# validated encoder; completion of sparse output is an independent operation.
# FFmpeg 9 already selects low-latency HEVC only on Apple Silicon.
# Preserve that upstream condition and record the same accepted selection.
replace('    if ((avctx->flags & AV_CODEC_FLAG_LOW_DELAY) &&\n        ((avctx->codec_id == AV_CODEC_ID_H264) || (TARGET_CPU_ARM64 && avctx->codec_id == AV_CODEC_ID_HEVC))) {', '    if ((avctx->flags & AV_CODEC_FLAG_LOW_DELAY) &&\n        ((avctx->codec_id == AV_CODEC_ID_H264) || (TARGET_CPU_ARM64 && avctx->codec_id == AV_CODEC_ID_HEVC))) {\n        vtctx->la_live.low_latency_requested = 1;')
replace('''                                  &vtctx->session);

init_cleanup:''', '''                                  &vtctx->session);
    if (status && avctx->codec_id == AV_CODEC_ID_HEVC &&
        vtctx->la_live.low_latency_requested) {
        /* Only retry this optional selection; keep hardware requirement and
         * every media/rate property. Destroy a partially created session first. */
        av_log(avctx, AV_LOG_WARNING, "LetsAssist HEVC low-latency selection rejected; retry validated encoder\\n");
        if (vtctx->session) {
            VTCompressionSessionInvalidate(vtctx->session);
            CFRelease(vtctx->session); vtctx->session = NULL;
        }
        CFDictionaryRemoveValue(enc_info,
            compat_keys.kVTVideoEncoderSpecification_EnableLowLatencyRateControl);
        status = vtenc_create_encoder(avctx, codec_type, profile_level,
            gamma_level, enc_info, pixel_buffer_info, vtctx->constant_bit_rate,
            &vtctx->session);
    } else if (!status && vtctx->la_live.low_latency_requested) {
        vtctx->la_live.low_latency_created = 1;
    }
    av_log(avctx, AV_LOG_INFO, "LetsAssist low-latency selection: requested=%"PRIu64" created=%"PRIu64" (creation acceptance, not measured latency)\\n",
        vtctx->la_live.low_latency_requested, vtctx->la_live.low_latency_created);

init_cleanup:''')
new='#include "letsassist_vt_encoder.h"\n#include "libavutil/internal.h"\n#include "libavutil/time.h"\n'+new+'\n#include "letsassist_vt_rate.inc"\n'
for name in ('letsassist_vt_encoder.h','letsassist_vt_rate.inc'):
    (source/'libavcodec'/name).write_bytes((root/'native/macos'/name).read_bytes())
base.write_text(old);target.write_text(new)
meta.write_text(json.dumps({'base':sha(old),'patched':sha(new)},indent=2)+'\n')
print('Verified VT rate/drop adaptation:',source)
