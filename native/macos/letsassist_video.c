/* Small stable C ABI: FFmpeg structures never cross into Pascal. Single-owner
 * decoder; returned BGRA storage remains valid until the next receive/close. */
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <fenv.h>
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include "letsassist_gpu_video.h"
#include <libavcodec/videotoolbox.h>
#include <libavutil/hwcontext_videotoolbox.h>
#include <libavutil/time.h>
#include <libavutil/imgutils.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>
int NV12ToARGB(const uint8_t *,int,const uint8_t *,int,uint8_t *,int,int,int);
int I420ToARGB(const uint8_t *,int,const uint8_t *,int,const uint8_t *,int,uint8_t *,int,int,int);

typedef struct {
    AVCodecContext *codec;
    AVFrame *frame, *cpu;
    struct SwsContext *scale;
    uint8_t *pixels;
    size_t capacity;
    int prefer_hw, hardware;
    char error[256];
    int64_t next_stats, send_us, receive_us, readback_us, color_us, max_send_us;
    unsigned sends, frames;
} Decoder;
static int fail(Decoder *d, int code, const char *operation) {
    char detail[128]; av_strerror(code, detail, sizeof(detail));
    snprintf(d->error, sizeof(d->error), "%s: %s", operation, detail); return -1;
}
static enum AVPixelFormat format(AVCodecContext *ctx, const enum AVPixelFormat *formats) {
    Decoder *d = ctx->opaque;
    if (d->prefer_hw && ctx->hw_device_ctx)
        for (const enum AVPixelFormat *p=formats; *p != AV_PIX_FMT_NONE; p++)
            if (*p == AV_PIX_FMT_VIDEOTOOLBOX) return *p;
    if(d->prefer_hw)return AV_PIX_FMT_NONE; /* No hidden software fallback. */
    for (const enum AVPixelFormat *p=formats; *p != AV_PIX_FMT_NONE; p++) {
        const AVPixFmtDescriptor *desc = av_pix_fmt_desc_get(*p);
        if (desc && !(desc->flags & AV_PIX_FMT_FLAG_HWACCEL)) return *p;
    }
    return AV_PIX_FMT_NONE;
}
uint32_t la_mac_video_abi(void) { return 1; }
static void video_close(void *handle) {
    Decoder *d=handle; if (!d) return;
    avcodec_free_context(&d->codec); av_frame_free(&d->frame); av_frame_free(&d->cpu);
    sws_freeContext(d->scale); av_free(d->pixels); free(d);
}
static int video_open(uint32_t codec, uint32_t width, uint32_t height,
                      uint32_t prefer_hw, void **out, char *error, uint32_t capacity) {
    *out=NULL;
    if (codec>1 || !width || !height || width>8192 || height>8192 ||
        (uint64_t)width*height>33554432) {
        snprintf(error,capacity,"Unsupported codec or dimensions"); return -1;
    }
    Decoder *d=calloc(1,sizeof(*d));
    if (!d) { snprintf(error,capacity,"Decoder allocation failed"); return -1; }
    const AVCodec *c=avcodec_find_decoder(codec ? AV_CODEC_ID_HEVC : AV_CODEC_ID_H264);
    d->codec=avcodec_alloc_context3(c); d->frame=av_frame_alloc(); d->cpu=av_frame_alloc();
    if (!c || !d->codec || !d->frame || !d->cpu) goto allocation_failed;
    d->prefer_hw=prefer_hw; d->codec->opaque=d; d->codec->get_format=format;
    d->codec->width=width; d->codec->height=height; d->codec->max_pixels=33554432;
    /* Same low-delay policy as the Windows decoder. Frame threading keeps
     * the last desktop update buffered until another packet arrives, leaving
     * a closing-window animation visible indefinitely on an idle desktop. */
    d->codec->flags |= AV_CODEC_FLAG_LOW_DELAY;
    d->codec->thread_count=1; d->codec->pkt_timebase=(AVRational){1,1000};
    d->codec->thread_type=FF_THREAD_SLICE;
    if (prefer_hw) {
        /* Initialization failure is reported to the Pascal backend, which reopens
         * the same codec in software and uses shared keyframe recovery. */
        int hw=av_hwdevice_ctx_create(&d->codec->hw_device_ctx, AV_HWDEVICE_TYPE_VIDEOTOOLBOX, NULL, NULL, 0);
        if(hw<0){fail(d,hw,"Open VideoToolbox device");snprintf(error,capacity,"%s",d->error);video_close(d);return -1;}
    }
    int r=avcodec_open2(d->codec,c,NULL);
    if (r<0) { fail(d,r,"Open decoder"); snprintf(error,capacity,"%s",d->error); video_close(d); return -1; }
    *out=d; return 0;
allocation_failed:
    snprintf(error,capacity,"Decoder allocation failed"); video_close(d); return -1;
}
const char *la_mac_video_error(void *handle) { return ((Decoder*)handle)->error; }
static void video_stats(Decoder *d, int64_t color_start) {
    int64_t now=av_gettime_relative();d->color_us+=now-color_start;d->frames++;
    if(now<d->next_stats)return;
    printf("Video decode: %u packets/%u frames, VideoToolbox surface %d; send average/max %lld/%lld us, receive/readback/color average %lld/%lld/%lld us\n",
        d->sends,d->frames,d->hardware,(long long)(d->sends?d->send_us/d->sends:0),
        (long long)d->max_send_us,(long long)(d->receive_us/d->frames),(long long)(d->readback_us/d->frames),(long long)(d->color_us/d->frames));fflush(stdout);
    d->next_stats=now+5000000;d->send_us=d->receive_us=d->readback_us=d->color_us=d->max_send_us=0;d->sends=d->frames=0;
}
static int video_send(void *handle, const uint8_t *data, uint32_t bytes, int64_t pts) {
    Decoder *d=handle;
    if (!data || !bytes || bytes>32*1024*1024) return fail(d,AVERROR(EINVAL),"Invalid packet");
    AVPacket *p=av_packet_alloc(); if (!p) return fail(d,AVERROR(ENOMEM),"Packet");
    int64_t started=av_gettime_relative();
    int r=av_new_packet(p,bytes);
    if (r>=0) { memcpy(p->data,data,bytes); p->pts=pts; r=avcodec_send_packet(d->codec,p); }
    av_packet_free(&p);
    int64_t elapsed=av_gettime_relative()-started;d->send_us+=elapsed;d->sends++;
    if(elapsed>d->max_send_us)d->max_send_us=elapsed;
    if (r==AVERROR(EAGAIN)) return 1;
    return r<0 ? fail(d,r,"Decode packet") : 0;
}
static int video_drain(void *handle) {
    Decoder *d=handle; int r=avcodec_send_packet(d->codec,NULL);
    if (r==AVERROR(EAGAIN)) return 1;
    return (r<0 && r!=AVERROR_EOF) ? fail(d,r,"Drain") : 0;
}
static int video_convert(Decoder *,uint8_t **,uint32_t *,uint32_t *,uint32_t *,int64_t *,uint32_t *);
static int video_receive(void *handle, uint8_t **pixels, uint32_t *width,
                         uint32_t *height, uint32_t *stride, int64_t *pts, uint32_t *hardware) {
    Decoder *d=handle; *pixels=NULL;
    av_frame_unref(d->frame); av_frame_unref(d->cpu);
    int64_t receive_start=av_gettime_relative();
    int r=avcodec_receive_frame(d->codec,d->frame);
    if (r==AVERROR(EAGAIN) || r==AVERROR_EOF) return 0;
    if (r<0) return fail(d,r,"Receive frame");
    d->receive_us+=av_gettime_relative()-receive_start;
    return video_convert(d,pixels,width,height,stride,pts,hardware);
}
static int video_convert(Decoder *d, uint8_t **pixels, uint32_t *width,
                         uint32_t *height, uint32_t *stride, int64_t *pts, uint32_t *hardware) {
    int r;AVFrame *f=d->frame; d->hardware=(f->format==AV_PIX_FMT_VIDEOTOOLBOX);
    int64_t readback_start=av_gettime_relative();
    if (d->hardware) {
        r=av_hwframe_transfer_data(d->cpu,f,0); if (r<0) return fail(d,r,"VideoToolbox readback");
        d->cpu->colorspace=f->colorspace; d->cpu->color_range=f->color_range;
        d->cpu->color_primaries=f->color_primaries; d->cpu->color_trc=f->color_trc; f=d->cpu;
    }
    d->readback_us+=av_gettime_relative()-readback_start;
    int64_t color_start=av_gettime_relative();
    if (f->width<=0 || f->height<=0 || f->width>8192 || f->height>8192 ||
        (uint64_t)f->width*f->height>33554432) return fail(d,AVERROR(EINVAL),"Frame dimensions");
    size_t size=(size_t)f->width*f->height*4;
    if (size>d->capacity) {
        uint8_t *p=av_realloc(d->pixels,size); if (!p) return fail(d,AVERROR(ENOMEM),"BGRA frame");
        d->pixels=p; d->capacity=size;
    }
    /* Match RustDesk's libyuv readback for the reference BT.601 limited path.
     * Preserve metadata handling for other peers instead of assuming BT.601. */
    if(f->colorspace!=AVCOL_SPC_BT709 && f->color_range!=AVCOL_RANGE_JPEG &&
       (f->format==AV_PIX_FMT_NV12 || f->format==AV_PIX_FMT_YUV420P)) {
        r=f->format==AV_PIX_FMT_NV12?
            NV12ToARGB(f->data[0],f->linesize[0],f->data[1],f->linesize[1],d->pixels,f->width*4,f->width,f->height):
            I420ToARGB(f->data[0],f->linesize[0],f->data[1],f->linesize[1],f->data[2],f->linesize[2],d->pixels,f->width*4,f->width,f->height);
        if(r)return fail(d,AVERROR(EINVAL),"libyuv readback");
        *pixels=d->pixels;*width=f->width;*height=f->height;*stride=f->width*4;
        video_stats(d,color_start);
        *pts=d->frame->best_effort_timestamp;*hardware=d->hardware;return 1;
    }
    d->scale=sws_getCachedContext(d->scale,f->width,f->height,f->format,
        f->width,f->height,AV_PIX_FMT_BGRA,SWS_BILINEAR,NULL,NULL,NULL);
    if (!d->scale) return fail(d,AVERROR(ENOMEM),"Color converter");
    const int *coeff=sws_getCoefficients(f->colorspace==AVCOL_SPC_BT709 ? SWS_CS_ITU709 : SWS_CS_ITU601);
    sws_setColorspaceDetails(d->scale,coeff,f->color_range==AVCOL_RANGE_JPEG,coeff,1,0,1<<16,1<<16);
    uint8_t *dest[4]={d->pixels,NULL,NULL,NULL}; int lines[4]={f->width*4,0,0,0};
    r=sws_scale(d->scale,(const uint8_t*const*)f->data,f->linesize,0,f->height,dest,lines);
    if (r!=f->height) return fail(d,AVERROR(EINVAL),"Convert frame");
    video_stats(d,color_start);
    *pixels=d->pixels; *width=f->width; *height=f->height; *stride=lines[0];
    *pts=d->frame->best_effort_timestamp; *hardware=d->hardware; return 1;
}

/* Native media frameworks expect non-trapping floating point. With decoding
 * on the caller thread, Pascal's enabled traps can otherwise reach Metal
 * initialization (also inherited by its dispatch workers). Scope the native
 * environment to each ABI call and restore the caller's complete FP state. */
int la_mac_video_open(uint32_t codec, uint32_t width, uint32_t height,
                      uint32_t prefer_hw, void **out, char *error, uint32_t capacity) {
    fenv_t saved; feholdexcept(&saved);
    int r=video_open(codec,width,height,prefer_hw,out,error,capacity);
    fesetenv(&saved); return r;
}
void la_mac_video_close(void *handle) {
    fenv_t saved; feholdexcept(&saved);
    video_close(handle); fesetenv(&saved);
}
int la_mac_video_send(void *handle, const uint8_t *data, uint32_t bytes, int64_t pts) {
    fenv_t saved; feholdexcept(&saved);
    int r=video_send(handle,data,bytes,pts); fesetenv(&saved); return r;
}
int la_mac_video_drain(void *handle) {
    fenv_t saved; feholdexcept(&saved);
    int r=video_drain(handle); fesetenv(&saved); return r;
}
int la_mac_video_receive(void *handle, uint8_t **pixels, uint32_t *width,
                         uint32_t *height, uint32_t *stride, int64_t *pts, uint32_t *hardware) {
    fenv_t saved; feholdexcept(&saved);
    int r=video_receive(handle,pixels,width,height,stride,pts,hardware);
    fesetenv(&saved); return r;
}

/* A standalone frame reference survives both the next receive and decoder close.
 * Its CPU storage/converter are allocated only by the compatibility path. */
typedef struct { Decoder view; } VideoSurface;
static void complete_attachment(CVPixelBufferRef buffer,CFStringRef key,CFStringRef value) {
    CFTypeRef existing=CVBufferCopyAttachment(buffer,key,NULL);
    if(value && !existing)CVBufferSetAttachment(buffer,key,value,kCVAttachmentMode_ShouldPropagate);
    if(existing)CFRelease(existing);
}
int la_mac_video_decoder_hardware(void *handle) {
    Decoder *d=handle;
    /* Public FFmpeg hwaccel_context is optional. Never reinterpret its private
     * state to claim physical hardware use when the session isn't exposed. */
    if(!d->prefer_hw)return 0;
    AVVideotoolboxContext *vt=d->codec->hwaccel_context;
    if(!vt || !vt->session)return -1;
    CFTypeRef value=NULL;
    OSStatus status=VTSessionCopyProperty(vt->session,
        kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,NULL,&value);
    int result=-1;
    if(status==noErr && value && CFGetTypeID(value)==CFBooleanGetTypeID())
        result=CFBooleanGetValue(value)?1:0;
    if(value)CFRelease(value);
    return result;
}
static int video_receive_surface(Decoder *d,void **surface,uint8_t **pixels,
    uint32_t *width,uint32_t *height,uint32_t *stride,int64_t *pts,uint32_t *hardware) {
    *surface=NULL;*pixels=NULL;
    av_frame_unref(d->frame);av_frame_unref(d->cpu);
    int64_t started=av_gettime_relative();
    int r=avcodec_receive_frame(d->codec,d->frame);
    d->receive_us+=av_gettime_relative()-started;
    if(r==AVERROR(EAGAIN) || r==AVERROR_EOF)return 0;
    if(r<0)return fail(d,r,"Receive surface");
    AVFrame *f=d->frame;
    if(f->format!=AV_PIX_FMT_VIDEOTOOLBOX)
        return video_convert(d,pixels,width,height,stride,pts,hardware);
    if(f->width<=0 || f->height<=0 || f->width>8192 || f->height>8192 ||
       (uint64_t)f->width*f->height>33554432 || !f->data[3])
        return fail(d,AVERROR(EINVAL),"Surface dimensions");
    VideoSurface *s=calloc(1,sizeof(*s));
    if(!s)return fail(d,AVERROR(ENOMEM),"Surface lease");
    s->view.frame=av_frame_clone(f);
    if(!s->view.frame){free(s);return fail(d,AVERROR(ENOMEM),"Surface reference");}
    CVPixelBufferRef buffer=(CVPixelBufferRef)f->data[3];
    /* FFmpeg propagates authoritative frame metadata. Fill absent attachments
     * only, using explicit stream values; never infer BT.709 from dimensions. */
    complete_attachment(buffer,kCVImageBufferYCbCrMatrixKey,
        av_map_videotoolbox_color_matrix_from_av(f->colorspace));
    complete_attachment(buffer,kCVImageBufferColorPrimariesKey,
        av_map_videotoolbox_color_primaries_from_av(f->color_primaries));
    complete_attachment(buffer,kCVImageBufferTransferFunctionKey,
        av_map_videotoolbox_color_trc_from_av(f->color_trc));
    *surface=s;*width=f->width;*height=f->height;*stride=f->width*4;
    *pts=f->best_effort_timestamp;*hardware=1;d->hardware=1;
    video_stats(d,av_gettime_relative());
    return 1;
}
int la_mac_video_receive_surface(void *handle,void **surface,uint8_t **pixels,
    uint32_t *width,uint32_t *height,uint32_t *stride,int64_t *pts,uint32_t *hardware) {
    fenv_t saved;feholdexcept(&saved);
    int r=video_receive_surface(handle,surface,pixels,width,height,stride,pts,hardware);
    fesetenv(&saved);return r;
}
void *la_mac_video_surface_buffer(void *surface) {
    return ((VideoSurface*)surface)->view.frame->data[3];
}
int la_mac_video_surface_materialize(void *surface,uint8_t **pixels,uint32_t *stride) {
    VideoSurface *s=surface;Decoder *d=&s->view;
    fenv_t saved;feholdexcept(&saved);
    if(!d->cpu)d->cpu=av_frame_alloc();
    uint32_t width,height,hardware;int64_t pts;
    int r=d->cpu?video_convert(d,pixels,&width,&height,stride,&pts,&hardware):-1;
    fesetenv(&saved);return r;
}
void la_mac_video_surface_release(void *surface) {
    if(!surface)return;
    VideoSurface *s=surface;
    fenv_t saved;feholdexcept(&saved);
    av_frame_free(&s->view.frame);av_frame_free(&s->view.cpu);
    sws_freeContext(s->view.scale);av_free(s->view.pixels);free(s);
    fesetenv(&saved);
}
