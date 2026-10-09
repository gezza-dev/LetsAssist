/* Darwin implementation of the existing encoder ABI. Pascal framing, pacing,
 * keyframe policy and backpressure remain in the shared Windows pipeline. */
#include "../../src/video/ffmpeg/letsassist_ffmpeg.h"
#include <libavcodec/avcodec.h>
#include <libavutil/opt.h>
#include <libavutil/time.h>
#include <libswscale/swscale.h>
#include <fenv.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <CoreVideo/CoreVideo.h>
#include <libavutil/buffer.h>
#include <math.h>
#include <pthread.h>
/* libyuv exposes these standard C functions; BGRA is ARGB in byte order. */
int ARGBToNV12(const uint8_t *,int,uint8_t *,int,uint8_t *,int,int,int);
#include "letsassist_vt_encoder.h"
typedef struct {
    AVCodecContext *codec;AVFrame *frame;AVPacket *packet;struct SwsContext *scale;
    int opened, software;
    LAVTOutputReady ready; void *ready_context;
    int ready_only;
    LAVTOutputTrace output_trace;
    uint32_t requested;uint64_t frames,prep_us,send_us,receive_us;char error[512];
    uint64_t inputs,packets_received;int64_t next_statistics;
    int repeats,have_origin;int64_t origin,clock_origin_us,last_pts,next_repeat;
    int64_t first_send_us;unsigned packets;
    pthread_t owner;
    int64_t last_submit_finished_us, last_idle_completed_pts;
} MacEncoder;

static int fail(MacEncoder *e,int r,const char *op) { char msg[128];av_strerror(r,msg,sizeof(msg));snprintf(e->error,sizeof(e->error),"%s: %s",op,msg);return -1; }
uint32_t la_ffmpeg_abi(void) { return 3; }
const char *la_ffmpeg_error(void *p) { return ((MacEncoder*)p)->error; }
const char *la_ffmpeg_encoder_name(void *p) {
    MacEncoder *e=p;
    return e->codec->codec->name;
}
/* Counts the public FFmpeg boundary, not private VT callbacks. No policy change. */
static void encoder_stats(MacEncoder *e,int final) {
    int64_t now=av_gettime_relative();
    if(!final && now<e->next_statistics)return;
    LAVTEncoderStatistics stats={0};
    if(e->codec && e->codec->codec && e->codec->priv_data &&
       !e->software && av_letsassist_vt_statistics(e->codec,&stats,sizeof(stats))==0)
      fprintf(stderr,"VideoToolbox encoder%s: input=%llu pictures=%llu packets=%llu; VT callbacks=%llu dropped=%llu null=%llu errors=%llu pending=%llu nodes=%llu/%llu; rate requested/accepted/limit=%llu/%llu/%llu failure=%llu limits supported=%llu\n",
       final?" final":"",(unsigned long long)e->inputs,(unsigned long long)e->frames,
       (unsigned long long)e->packets_received,(unsigned long long)stats.callbacks,
       (unsigned long long)stats.dropped,(unsigned long long)stats.null_samples,
       (unsigned long long)stats.callback_errors,(unsigned long long)stats.pending,
       (unsigned long long)stats.nodes_allocated,(unsigned long long)stats.nodes_freed,
       (unsigned long long)stats.requested_bps,(unsigned long long)stats.accepted_bps,
       (unsigned long long)stats.limit_bps,(unsigned long long)stats.rate_failures,
       (unsigned long long)stats.limit_supported);
    LAVTEncoderTiming timing={0};
    if(e->codec && e->opened && !e->software && av_letsassist_vt_timing(e->codec,&timing,sizeof(timing))==0)
        fprintf(stderr,"VideoToolbox timing%s: submissions=%llu submit average/max=%llu/%llu us; timed callbacks=%llu submit-to-callback average/max=%llu/%llu us (includes native queue; not pure hardware time)\n",
            final?" final":"",(unsigned long long)timing.submissions,
            (unsigned long long)(timing.submissions?timing.submit_us/timing.submissions:0),
            (unsigned long long)timing.submit_max_us,(unsigned long long)timing.callbacks,
            (unsigned long long)(timing.callbacks?timing.callback_us/timing.callbacks:0),
            (unsigned long long)timing.callback_max_us);
    e->next_statistics=now+5000000;
}
void la_ffmpeg_close(void *p) {
    if(!p)return;fenv_t saved;feholdexcept(&saved);MacEncoder *e=p;
    if(e->opened)encoder_stats(e,1);
    if (e->opened && !e->software) av_letsassist_vt_output_notify(e->codec, NULL, NULL);
    avcodec_free_context(&e->codec);av_frame_free(&e->frame);av_packet_free(&e->packet);sws_freeContext(e->scale);free(e);fesetenv(&saved);
}
/* The SCK surface is requested as sRGB + BT.601 matrix, 420v. Explicit
 * attachments take precedence; never label sRGB primaries/transfer SMPTE170M.
 * Missing tags are resolved from that requested capture contract, not size. */
static int la_surface_color(CVPixelBufferRef p,int *matrix,int *pri,int *trc) {
    if(!p || CVPixelBufferGetPixelFormatType(p)!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
       CVPixelBufferGetPlaneCount(p)!=2)return -1;
    CFTypeRef m=CVBufferCopyAttachment(p,kCVImageBufferYCbCrMatrixKey,NULL);
    CFTypeRef c=CVBufferCopyAttachment(p,kCVImageBufferColorPrimariesKey,NULL);
    CFTypeRef t=CVBufferCopyAttachment(p,kCVImageBufferTransferFunctionKey,NULL);
    *matrix=AVCOL_SPC_SMPTE170M;*pri=AVCOL_PRI_BT709;*trc=AVCOL_TRC_IEC61966_2_1;
    int invalid=0;
    if(m && !CFEqual(m,kCVImageBufferYCbCrMatrix_ITU_R_601_4))invalid=1;
    if(c && !CFEqual(c,kCVImageBufferColorPrimaries_ITU_R_709_2))invalid=1;
    if(t) {
        if(CFEqual(t,kCVImageBufferTransferFunction_sRGB))*trc=AVCOL_TRC_IEC61966_2_1;
        else if(CFEqual(t,kCVImageBufferTransferFunction_ITU_R_709_2))*trc=AVCOL_TRC_BT709;
        else invalid=1;
    }
    if(m)CFRelease(m);if(c)CFRelease(c);if(t)CFRelease(t);
    return invalid?-1:0;
}
static void release_capture_buffer(void *opaque,uint8_t *data) {
    (void)opaque;CVPixelBufferRelease((CVPixelBufferRef)data);
}
static int open_encoder(uint32_t codec,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t cap
    ,CVPixelBufferRef input,int software
) {
    *out=NULL;
    if(codec>1 || !w || !h || (w&1) || (h&1) || w>8192 || h>8192 || (uint64_t)w*h>33554432 || !fn || !fd || !rate) {snprintf(error,cap,"Invalid encoder configuration");return -1;}
    MacEncoder *e=calloc(1,sizeof(*e));if(!e){snprintf(error,cap,"Encoder allocation failed");return -1;}
    e->software=software;e->owner=pthread_self();e->last_idle_completed_pts=AV_NOPTS_VALUE;
    const AVCodec *c=avcodec_find_encoder_by_name(software?(codec?"libx265":"libx264"):(codec?"hevc_videotoolbox":"h264_videotoolbox"));
    if(!c){snprintf(error,cap,"Requested encoder is unavailable");free(e);return -1;}
    e->codec=avcodec_alloc_context3(c);e->frame=av_frame_alloc();e->packet=av_packet_alloc();
    if(!e->codec || !e->frame || !e->packet){snprintf(error,cap,"Encoder allocation failed");la_ffmpeg_close(e);return -1;}
    AVCodecContext *v=e->codec;v->width=w;v->height=h;v->pix_fmt=software?AV_PIX_FMT_YUV420P:AV_PIX_FMT_NV12;
    v->time_base=(AVRational){1,1000};v->framerate=(AVRational){fn,fd};v->bit_rate=rate;e->requested=rate;
    v->gop_size=fn/fd*2;v->max_b_frames=0;v->flags|=AV_CODEC_FLAG_LOW_DELAY;
    v->colorspace=AVCOL_SPC_SMPTE170M;v->color_range=AVCOL_RANGE_MPEG;
    v->color_primaries=AVCOL_PRI_BT709;v->color_trc=AVCOL_TRC_IEC61966_2_1;
    AVDictionary *opts=NULL;av_dict_set(&opts,"realtime","1",0);av_dict_set(&opts,"allow_sw","0",0);
    {
        /* Low-latency VideoToolbox: rate and FPS come from the shared profile.
         * Retain the validated uncapped native window; shared ABR/backpressure
         * control the target and transport pressure. */
        v->rc_max_rate=0;
        v->gop_size=INT32_MAX;v->keyint_min=INT32_MAX;
        v->slices=1;v->thread_type=FF_THREAD_SLICE;v->thread_count=1;
        v->profile=codec?FF_PROFILE_HEVC_MAIN:FF_PROFILE_H264_HIGH;v->flags|=AV_CODEC_FLAG2_LOCAL_HEADER;
        av_dict_set(&opts,"prio_speed","1",0);
    }
    if(software) {
        av_dict_free(&opts);
        av_dict_set(&opts,"preset","ultrafast",0);
        av_dict_set(&opts,"tune","zerolatency",0);
        av_dict_set(&opts,"forced-idr","1",0);
        v->gop_size=INT32_MAX;v->keyint_min=INT32_MAX;
        v->thread_count=4;v->rc_max_rate=rate;v->rc_buffer_size=rate;
        /* Single frame thread avoids queued-frame latency; WPP distributes CTU
         * rows across a bounded CPU pool. SIMD uses runtime CPU detection. */
        av_dict_set(&opts,codec?"x265-params":"x264-params",
            codec?"repeat-headers=1:annexb=1:bframes=0:rc-lookahead=0:scenecut=0:frame-threads=1:pools=4:wpp=1:log-level=error":
                  "repeat-headers=1:annexb=1:bframes=0:rc-lookahead=0:scenecut=0",0);
    }
    if(input) {
        int pri,trc,matrix;
        if(la_surface_color(input,&matrix,&pri,&trc) ||
           CVPixelBufferGetWidth(input)!=w || CVPixelBufferGetHeight(input)!=h) {
            snprintf(error,cap,"Capture surface color or dimensions are unsupported");
            av_dict_free(&opts);la_ffmpeg_close(e);return -1;
        }
        v->pix_fmt=AV_PIX_FMT_VIDEOTOOLBOX;v->sw_pix_fmt=AV_PIX_FMT_NV12;
        v->color_range=AVCOL_RANGE_MPEG;v->colorspace=matrix;
        v->color_primaries=pri;v->color_trc=trc;
        fprintf(stderr,"VideoToolbox input surface: AV_PIX_FMT_VIDEOTOOLBOX NV12; matrix=%d range=%d primaries=%d transfer=%d; retain only, no pixel copy\n",matrix,v->color_range,pri,trc);
    }
    int r=avcodec_open2(v,c,&opts);av_dict_free(&opts);
    if(r<0){fail(e,r,software?"Open software encoder":"Open VideoToolbox");snprintf(error,cap,"%s",e->error);la_ffmpeg_close(e);return -1;}
    e->opened=1;
    e->frame->format=v->pix_fmt;e->frame->width=w;e->frame->height=h;
    e->frame->colorspace=v->colorspace;e->frame->color_range=v->color_range;
    e->frame->color_primaries=v->color_primaries;e->frame->color_trc=v->color_trc;
    r=software?0:av_letsassist_vt_set_rate(v,e->requested);
    if(r<0){snprintf(error,cap,"VideoToolbox initial bitrate verification failed");la_ffmpeg_close(e);return -1;}
    if(!input)
    r=av_frame_get_buffer(e->frame,
        64
    );
    if(r<0){fail(e,r,"Allocate NV12");snprintf(error,cap,"%s",e->error);la_ffmpeg_close(e);return -1;}
    *out=e;return 0;
}
int la_ffmpeg_open_codec(uint32_t codec,void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t cap) {
    (void)device;fenv_t saved;feholdexcept(&saved);int r=open_encoder(codec,w,h,fn,fd,rate,out,error,cap
        ,NULL,0
    );fesetenv(&saved);return r;
}
int la_ffmpeg_open(uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t cap) {return la_ffmpeg_open_codec(0,NULL,w,h,fn,fd,rate,out,error,cap);}
int la_ffmpeg_open_software_codec(uint32_t codec,void *unused,uint32_t w,uint32_t h,
    uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t cap) {
    (void)unused;fenv_t saved;feholdexcept(&saved);
    int r=open_encoder(codec,w,h,fn,fd,rate,out,error,cap,NULL,1);
    fesetenv(&saved);return r;
}
static int submit_prepared(MacEncoder *e,int64_t pts,uint32_t key,int64_t started) {
    int r;
    e->frame->pts=pts;e->frame->pict_type=key?AV_PICTURE_TYPE_I:AV_PICTURE_TYPE_NONE;
    {
        if(!e->have_origin){e->origin=pts;e->clock_origin_us=av_gettime_relative();e->have_origin=1;}
        e->frame->pts=pts-e->origin;
        if(e->frames && e->frame->pts<=e->last_pts)e->frame->pts=e->last_pts+1;
    }
    e->prep_us+=av_gettime_relative()-started;started=av_gettime_relative();
    if(!e->frames)e->first_send_us=started;
    r=avcodec_send_frame(e->codec,e->frame);e->send_us+=av_gettime_relative()-started;
    if(r==AVERROR(EAGAIN))return 1;if(r<0)return fail(e,r,"Encode frame");e->frames++;
    e->inputs++;
    e->last_pts=e->frame->pts;e->repeats=0;e->next_repeat=av_gettime_relative()+33334;
    e->last_submit_finished_us=av_gettime_relative();
    if(e->software && e->ready)e->ready(e->ready_context);
    return 0;
}
int la_ffmpeg_open_cvpixelbuffer(uint32_t codec,void *buffer,uint32_t w,uint32_t h,
    uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t cap) {
    if(!buffer){snprintf(error,cap,"Native capture buffer is required");return -1;}
    fenv_t saved;feholdexcept(&saved);
    int r=open_encoder(codec,w,h,fn,fd,rate,out,error,cap,buffer,0);
    fesetenv(&saved);return r;
}
int la_ffmpeg_send_cvpixelbuffer(void *handle,void *buffer,int64_t pts,uint32_t key) {
    MacEncoder *e=handle;CVPixelBufferRef p=buffer;
    int matrix,pri,trc;
    if(!e || e->codec->pix_fmt!=AV_PIX_FMT_VIDEOTOOLBOX ||
       la_surface_color(p,&matrix,&pri,&trc) ||
       matrix!=(int)e->codec->colorspace || pri!=(int)e->codec->color_primaries ||
       trc!=(int)e->codec->color_trc ||
       CVPixelBufferGetWidth(p)!=(size_t)e->codec->width ||
       CVPixelBufferGetHeight(p)!=(size_t)e->codec->height)
        return e?fail(e,AVERROR(EINVAL),"Native capture color/dimensions changed"):-1;
    fenv_t saved;feholdexcept(&saved);int64_t started=av_gettime_relative();
    av_frame_unref(e->frame);
    e->frame->format=AV_PIX_FMT_VIDEOTOOLBOX;
    e->frame->width=e->codec->width;e->frame->height=e->codec->height;
    e->frame->colorspace=matrix;e->frame->color_range=AVCOL_RANGE_MPEG;
    e->frame->color_primaries=pri;e->frame->color_trc=trc;
    CVPixelBufferRetain(p);
    e->frame->buf[0]=av_buffer_create((uint8_t *)p,1,release_capture_buffer,NULL,AV_BUFFER_FLAG_READONLY);
    if(!e->frame->buf[0]){CVPixelBufferRelease(p);fesetenv(&saved);return fail(e,AVERROR(ENOMEM),"Native capture lease");}
    e->frame->data[3]=(uint8_t *)p;
    int r=submit_prepared(e,pts,key,started);fesetenv(&saved);return r;
}
static int send_pixels(MacEncoder *e,const uint8_t *pixels,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key,int nv12) {
    int w=e->codec->width,h=e->codec->height;
    if(e->codec->pix_fmt==AV_PIX_FMT_VIDEOTOOLBOX)return fail(e,AVERROR(EINVAL),"Packed input to surface encoder");
    if(!pixels || stride<(uint32_t)w*(nv12?1:4) || bytes<(uint64_t)stride*(nv12?h+h/2:h))return fail(e,AVERROR(EINVAL),"Input frame");
    int64_t started=av_gettime_relative();int r=av_frame_make_writable(e->frame);if(r<0)return fail(e,r,"Writable frame");
    if(e->software) {
        const uint8_t *source[4]={pixels,nv12?pixels+(size_t)stride*h:NULL,NULL,NULL};
        int lines[4]={(int)stride,nv12?(int)stride:0,0,0};
        e->scale=sws_getCachedContext(e->scale,w,h,nv12?AV_PIX_FMT_NV12:AV_PIX_FMT_BGRA,
            w,h,e->codec->pix_fmt,SWS_BILINEAR,NULL,NULL,NULL);
        if(!e->scale)return fail(e,AVERROR(ENOMEM),"Software color converter");
        const int *coeff=sws_getCoefficients(SWS_CS_ITU601);
        sws_setColorspaceDetails(e->scale,coeff,nv12?0:1,coeff,0,0,1<<16,1<<16);
        if(sws_scale(e->scale,source,lines,0,h,e->frame->data,e->frame->linesize)!=h)
            return fail(e,AVERROR(EINVAL),"Software color conversion");
        return submit_prepared(e,pts,key,started);
    }
    if(nv12) {
        for(int y=0;y<h;y++)memcpy(e->frame->data[0]+y*e->frame->linesize[0],pixels+y*stride,w);
        for(int y=0;y<h/2;y++)memcpy(e->frame->data[1]+y*e->frame->linesize[1],pixels+(h+y)*stride,w);
    }else {
        if(ARGBToNV12(pixels,stride,e->frame->data[0],e->frame->linesize[0],
            e->frame->data[1],e->frame->linesize[1],w,h))return fail(e,AVERROR(EINVAL),"libyuv color conversion");
    }
    return submit_prepared(e,pts,key,started);
}

int la_ffmpeg_send(void *p,const uint8_t *pixels,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key) {
    fenv_t saved;feholdexcept(&saved);int r=send_pixels(p,pixels,bytes,stride,pts,key,0);fesetenv(&saved);return r;
}
int la_ffmpeg_send_nv12(void *p,const uint8_t *pixels,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key) {
    fenv_t saved;feholdexcept(&saved);int r=send_pixels(p,pixels,bytes,stride,pts,key,1);fesetenv(&saved);return r;
}
int la_ffmpeg_receive(void *p,const uint8_t **data,uint32_t *bytes,int64_t *pts,uint32_t *key) {
    fenv_t saved;feholdexcept(&saved);MacEncoder *e=p;av_packet_unref(e->packet);int64_t start=av_gettime_relative();
    int r=avcodec_receive_packet(e->codec,e->packet);
    if (r == AVERROR(EAGAIN) && !e->software && e->packets_received > 0)
        r = av_letsassist_vt_receive_pending(e->codec, e->packet);
    /* Bounded startup feed of the retained picture, stopped by first output.
     * The shared refresh/idle policy owns subsequent input. Normal callback
     * draining never submits a picture or waits for CompleteFrames. */
    if(r==AVERROR(EAGAIN)
        && !e->software && !e->ready_only
        && e->frames && !e->packets_received &&
        e->repeats<10 && av_gettime_relative()>=e->next_repeat) {
        e->frame->pts=(av_gettime_relative()-e->clock_origin_us)/1000;
        if(e->frame->pts<=e->last_pts)e->frame->pts=e->last_pts+1;
        e->frame->pict_type=AV_PICTURE_TYPE_NONE;
        r=e->codec->pix_fmt==AV_PIX_FMT_VIDEOTOOLBOX?0:av_frame_make_writable(e->frame);
        if(r>=0)r=avcodec_send_frame(e->codec,e->frame);
        if(r>=0) {
            e->last_pts=e->frame->pts;e->repeats++;e->frames++;
            e->last_submit_finished_us=av_gettime_relative();
            e->next_repeat=av_gettime_relative()+33334;
            r=avcodec_receive_packet(e->codec,e->packet);
        }
    }
    e->receive_us+=av_gettime_relative()-start;
    if(r==AVERROR(EAGAIN) && !e->software && e->frames && !e->packets_received &&
       av_gettime_relative()-e->first_send_us>2000000)
        r=AVERROR(ETIMEDOUT);
    if(r==AVERROR(EAGAIN))r=1;else if(r==AVERROR_EOF)r=2;else if(r<0)r=fail(e,r,"Receive packet");
    else {
        memset(&e->output_trace, 0, sizeof(e->output_trace));
        if (!e->software && !av_letsassist_vt_output_trace(e->codec, e->packet->pts,
                &e->output_trace, sizeof(e->output_trace)))
            e->output_trace.received_us = av_gettime_relative();
        *data=e->packet->data;*bytes=e->packet->size;*pts=e->packet->pts;
        if(*pts!=AV_NOPTS_VALUE)*pts+=e->origin;
        *key=(e->packet->flags&AV_PKT_FLAG_KEY)!=0;
        e->packets_received++;
        if(!e->packets++)fprintf(stderr,"FFmpeg first packet: %s, %lld us from first submission, %u bytes, keyframe %u\n",
            e->codec->codec->name,(long long)(av_gettime_relative()-e->first_send_us),*bytes,*key);
    }
    encoder_stats(e,0);
    fesetenv(&saved);return r;
}
int la_ffmpeg_drain(void *p) {
    fenv_t saved;feholdexcept(&saved);MacEncoder *e=p;int r=avcodec_send_frame(e->codec,NULL);
    r=r==AVERROR(EAGAIN)?1:r==AVERROR_EOF?0:r<0?fail(e,r,"Drain"):0;fesetenv(&saved);return r;
}
int la_ffmpeg_bitrate(void *p,uint32_t rate) {
    MacEncoder *e=p;
    if(rate<50000 || rate>100000000)return fail(e,AVERROR(EINVAL),"Bitrate");
    e->requested=rate;
    if(e->software)return -2;
    fenv_t saved;feholdexcept(&saved);
    int status=av_letsassist_vt_set_rate(e->codec,rate);
    fesetenv(&saved);
    if(status<0) {
        fail(e,status,"VideoToolbox bitrate property rejected; reopen required");
        return -2; /* Recoverable rejection, unlike a fatal codec input error. */
    }
    return 0;
}
int la_ffmpeg_state(void *p,uint32_t *requested,uint32_t *accepted,uint32_t *limit) {
    MacEncoder *e=p;*requested=e->requested;*accepted=0;*limit=0;
    if(e->software){*accepted=(uint32_t)e->codec->bit_rate;return 0;}
    LAVTEncoderStatistics stats;
    if(av_letsassist_vt_statistics(e->codec,&stats,sizeof(stats))<0)return -1;
    *accepted=(uint32_t)stats.accepted_bps;*limit=(uint32_t)stats.limit_bps;
    return 0;
}
int la_ffmpeg_encoder_diagnostics(void *p,LAVTEncoderStatistics *out,uint32_t size) {
    MacEncoder *e=p;
    if(e->software){if(!out || size!=sizeof(*out))return -1;memset(out,0,size);return 0;}
    return av_letsassist_vt_statistics(e->codec,out,size);
}
int la_ffmpeg_metrics(void *p,uint64_t *frames,uint64_t *prep,uint64_t *send,uint64_t *receive) {MacEncoder *e=p;*frames=e->frames;*prep=e->prep_us;*send=e->send_us;*receive=e->receive_us;return 0;}

/* Opening succeeds even when Apple's Intel HEVC service fails on its first
 * picture. Require actual hardware output after opening AND reopening before
 * advertising capture; shared negotiation already falls back to H.264. */
static uint32_t probe_codec(uint32_t codec,char *error,uint32_t cap) {
    const uint32_t w=codec?2560:320,h=codec?1440:240;
    const size_t bytes=(size_t)w*h*3/2;
    uint8_t *pixels=malloc(bytes);
    if(!pixels){snprintf(error,cap,"Hardware codec probe allocation failed");return 0;}
    memset(pixels,96,(size_t)w*h);memset(pixels+(size_t)w*h,128,(size_t)w*h/2);
    uint32_t usable=1;
    for(int cycle=0;cycle<2 && usable;cycle++) {
        void *handle=NULL;
        if(la_ffmpeg_open_codec(codec,NULL,w,h,24,1,12000000,&handle,error,cap)!=0){usable=0;break;}
        const int64_t timestamp=av_gettime()/1000;
        int r=la_ffmpeg_send_nv12(handle,pixels,bytes,w,timestamp,1);
        if(r<0)snprintf(error,cap,"Hardware codec probe: %s",la_ffmpeg_error(handle));
        else if(r!=0)snprintf(error,cap,"Hardware codec probe did not accept its first picture");
        else {
            const int64_t deadline=av_gettime_relative()+2000000;
            const uint8_t *data=NULL;uint32_t size=0,key=0;int64_t pts=0;
            do {
                r=la_ffmpeg_receive(handle,&data,&size,&pts,&key);
                if(r!=1)break;
                av_usleep(5000);
            }while(av_gettime_relative()<deadline);
            if(r<0)snprintf(error,cap,"Hardware codec probe: %s",la_ffmpeg_error(handle));
            else if(r!=0 || !data || !size || !key || pts!=timestamp) {
                snprintf(error,cap,"Hardware codec probe produced no valid first keyframe");r=-1;
            }
        }
        usable=(r==0);la_ffmpeg_close(handle);
    }
    free(pixels);return usable;
}
uint32_t la_ffmpeg_probe_h264(char *error,uint32_t cap) {
    fenv_t saved;feholdexcept(&saved);
    if(cap)error[0]=0;
    uint32_t result=probe_codec(0,error,cap);fesetenv(&saved);return result;
}
uint32_t la_ffmpeg_probe_hevc(char *error,uint32_t cap) {
    fenv_t saved;feholdexcept(&saved);
    if(cap)error[0]=0;
    uint32_t result=probe_codec(1,error,cap);fesetenv(&saved);return result;
}

int la_ffmpeg_output_notify(void *handle, LAVTOutputReady ready, void *context) {
    MacEncoder *e = handle;
    if(e->software){e->ready=ready;e->ready_context=context;return 0;}
    return av_letsassist_vt_output_notify(e->codec,
        ready, context);
}
int la_ffmpeg_output_trace(void *handle, LAVTOutputTrace *out, uint32_t size) {
    MacEncoder *e = handle;
    if (!out || size != sizeof(*out) || !e->output_trace.sequence) return 1;
    *out = e->output_trace; return 0;
}
uint64_t la_ffmpeg_clock_us(void) { return av_gettime_relative(); }

int la_ffmpeg_receive_ready(void *handle, const uint8_t **data, uint32_t *bytes, int64_t *pts, uint32_t *key) {
    MacEncoder *e = handle; e->ready_only = 1;
    int result = la_ffmpeg_receive(handle, data, bytes, pts, key);
    e->ready_only = 0; return result;
}

/* Diagnostic-only owner-thread snapshot. Existing statistics ABI is unchanged. */
int la_ffmpeg_native_timing(void *handle, LAVTEncoderTiming *out, uint32_t size) {
    MacEncoder *e = handle;
    if (!e || !out || size != sizeof(*out)) return -1;
    if(e->software){memset(out,0,size);out->submissions=out->callbacks=e->inputs;return 0;}
    return av_letsassist_vt_timing(e->codec, out, size);
}

/* Called only by the existing owner-thread output pump, after draining ready
 * packets. A new accepted input rearms it; continuous input never waits here.
 * The 68ms quiet interval is independent of rate/FPS/adaptive policy. */
int la_ffmpeg_complete_idle(void *handle) {
    MacEncoder *e=handle;
    if(!e || !pthread_equal(e->owner,pthread_self()))return -1;
    if(e->software)return 0;
    if(!e->opened || e->codec->codec_id!=AV_CODEC_ID_HEVC || !e->frames ||
       e->last_idle_completed_pts==e->last_pts ||
       av_gettime_relative()-e->last_submit_finished_us<68000)return 0;
    fenv_t saved;feholdexcept(&saved);
    int r=av_letsassist_vt_complete_pending(e->codec,e->last_pts);
    fesetenv(&saved);
    if(r<0)return fail(e,r,"Complete live HEVC output");
    /* Even naturally completed output must not cause repeated completion
     * calls for the same PTS. Ready packets are subsequently drained normally. */
    e->last_idle_completed_pts=e->last_pts;
    return r;
}
int la_ffmpeg_live_output(void *handle, LAVTLiveOutputStatistics *out, uint32_t size) {
    MacEncoder *e=handle;
    if(!e || !out || size!=sizeof(*out))return -1;
    if(e->software){memset(out,0,size);return 0;}
    return av_letsassist_vt_live_output(e->codec,out,size);
}

/* Catalogue availability is separate from the strict hardware output probes. */
uint32_t la_ffmpeg_software_codecs(void) {
    return (avcodec_find_encoder_by_name("libx264")?1:0) |
           (avcodec_find_encoder_by_name("libx265")?2:0);
}
