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
typedef struct {
    AVCodecContext *codec;AVFrame *frame;AVPacket *packet;struct SwsContext *scale;
    uint32_t requested;uint64_t frames,prep_us,send_us,receive_us;char error[512];
} MacEncoder;
static int fail(MacEncoder *e,int r,const char *op) { char msg[128];av_strerror(r,msg,sizeof(msg));snprintf(e->error,sizeof(e->error),"%s: %s",op,msg);return -1; }
uint32_t la_ffmpeg_abi(void) { return 3; }
const char *la_ffmpeg_error(void *p) { return ((MacEncoder*)p)->error; }
const char *la_ffmpeg_encoder_name(void *p) { return ((MacEncoder*)p)->codec->codec->name; }
void la_ffmpeg_close(void *p) {
    if(!p)return;fenv_t saved;feholdexcept(&saved);MacEncoder *e=p;
    avcodec_free_context(&e->codec);av_frame_free(&e->frame);av_packet_free(&e->packet);sws_freeContext(e->scale);free(e);fesetenv(&saved);
}
static int open_encoder(uint32_t codec,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t cap) {
    *out=NULL;
    if(codec>1 || !w || !h || (w&1) || (h&1) || w>8192 || h>8192 || (uint64_t)w*h>33554432 || !fn || !fd || !rate) {snprintf(error,cap,"Invalid encoder configuration");return -1;}
    MacEncoder *e=calloc(1,sizeof(*e));if(!e){snprintf(error,cap,"Encoder allocation failed");return -1;}
    const AVCodec *c=avcodec_find_encoder_by_name(codec?"hevc_videotoolbox":"h264_videotoolbox");
    if(!c){snprintf(error,cap,"VideoToolbox encoder is unavailable");free(e);return -1;}
    e->codec=avcodec_alloc_context3(c);e->frame=av_frame_alloc();e->packet=av_packet_alloc();
    if(!e->codec || !e->frame || !e->packet){snprintf(error,cap,"Encoder allocation failed");la_ffmpeg_close(e);return -1;}
    AVCodecContext *v=e->codec;v->width=w;v->height=h;v->pix_fmt=AV_PIX_FMT_NV12;
    v->time_base=(AVRational){1,1000};v->framerate=(AVRational){fn,fd};v->bit_rate=rate;e->requested=rate;
    v->gop_size=fn/fd*2;v->max_b_frames=0;v->flags|=AV_CODEC_FLAG_LOW_DELAY;
    v->colorspace=AVCOL_SPC_SMPTE170M;v->color_range=AVCOL_RANGE_MPEG;
    v->color_primaries=AVCOL_PRI_BT709;v->color_trc=AVCOL_TRC_IEC61966_2_1;
    AVDictionary *opts=NULL;av_dict_set(&opts,"realtime","1",0);av_dict_set(&opts,"allow_sw","1",0);
    int r=avcodec_open2(v,c,&opts);av_dict_free(&opts);
    if(r<0){fail(e,r,"Open VideoToolbox");snprintf(error,cap,"%s",e->error);la_ffmpeg_close(e);return -1;}
    e->frame->format=v->pix_fmt;e->frame->width=w;e->frame->height=h;
    e->frame->colorspace=v->colorspace;e->frame->color_range=v->color_range;
    e->frame->color_primaries=v->color_primaries;e->frame->color_trc=v->color_trc;
    r=av_frame_get_buffer(e->frame,32);
    if(r<0){fail(e,r,"Allocate NV12");snprintf(error,cap,"%s",e->error);la_ffmpeg_close(e);return -1;}
    *out=e;return 0;
}
int la_ffmpeg_open_codec(uint32_t codec,void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t cap) {
    (void)device;fenv_t saved;feholdexcept(&saved);int r=open_encoder(codec,w,h,fn,fd,rate,out,error,cap);fesetenv(&saved);return r;
}
int la_ffmpeg_open(uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t cap) {return la_ffmpeg_open_codec(0,NULL,w,h,fn,fd,rate,out,error,cap);}
static int send_pixels(MacEncoder *e,const uint8_t *pixels,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key,int nv12) {
    int w=e->codec->width,h=e->codec->height;
    if(!pixels || stride<(uint32_t)w*(nv12?1:4) || bytes<(uint64_t)stride*(nv12?h+h/2:h))return fail(e,AVERROR(EINVAL),"Input frame");
    int64_t started=av_gettime_relative();int r=av_frame_make_writable(e->frame);if(r<0)return fail(e,r,"Writable frame");
    if(nv12) {
        for(int y=0;y<h;y++)memcpy(e->frame->data[0]+y*e->frame->linesize[0],pixels+y*stride,w);
        for(int y=0;y<h/2;y++)memcpy(e->frame->data[1]+y*e->frame->linesize[1],pixels+(h+y)*stride,w);
    }else {
        e->scale=sws_getCachedContext(e->scale,w,h,AV_PIX_FMT_BGRA,w,h,AV_PIX_FMT_NV12,SWS_BILINEAR,NULL,NULL,NULL);
        if(!e->scale)return fail(e,AVERROR(ENOMEM),"Color conversion");
        const int *coeff=sws_getCoefficients(SWS_CS_ITU601);
        sws_setColorspaceDetails(e->scale,coeff,1,coeff,0,0,1<<16,1<<16);
        const uint8_t *src[4]={pixels,NULL,NULL,NULL};int lines[4]={(int)stride,0,0,0};
        if(sws_scale(e->scale,src,lines,0,h,e->frame->data,e->frame->linesize)!=h)return fail(e,AVERROR(EINVAL),"Color conversion");
    }
    e->frame->pts=pts;e->frame->pict_type=key?AV_PICTURE_TYPE_I:AV_PICTURE_TYPE_NONE;
    e->prep_us+=av_gettime_relative()-started;started=av_gettime_relative();
    r=avcodec_send_frame(e->codec,e->frame);e->send_us+=av_gettime_relative()-started;
    if(r==AVERROR(EAGAIN))return 1;if(r<0)return fail(e,r,"Encode frame");e->frames++;return 0;
}
int la_ffmpeg_send(void *p,const uint8_t *pixels,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key) {
    fenv_t saved;feholdexcept(&saved);int r=send_pixels(p,pixels,bytes,stride,pts,key,0);fesetenv(&saved);return r;
}
int la_ffmpeg_send_nv12(void *p,const uint8_t *pixels,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key) {
    fenv_t saved;feholdexcept(&saved);int r=send_pixels(p,pixels,bytes,stride,pts,key,1);fesetenv(&saved);return r;
}
int la_ffmpeg_receive(void *p,const uint8_t **data,uint32_t *bytes,int64_t *pts,uint32_t *key) {
    fenv_t saved;feholdexcept(&saved);MacEncoder *e=p;av_packet_unref(e->packet);int64_t start=av_gettime_relative();
    int r=avcodec_receive_packet(e->codec,e->packet);e->receive_us+=av_gettime_relative()-start;
    if(r==AVERROR(EAGAIN))r=1;else if(r==AVERROR_EOF)r=2;else if(r<0)r=fail(e,r,"Receive packet");
    else {*data=e->packet->data;*bytes=e->packet->size;*pts=e->packet->pts;*key=(e->packet->flags&AV_PKT_FLAG_KEY)!=0;}
    fesetenv(&saved);return r;
}
int la_ffmpeg_drain(void *p) {
    fenv_t saved;feholdexcept(&saved);MacEncoder *e=p;int r=avcodec_send_frame(e->codec,NULL);
    r=r==AVERROR(EAGAIN)?1:r==AVERROR_EOF?0:r<0?fail(e,r,"Drain"):0;fesetenv(&saved);return r;
}
int la_ffmpeg_bitrate(void *p,uint32_t rate) { MacEncoder *e=p;if(!rate)return fail(e,AVERROR(EINVAL),"Bitrate");e->requested=rate;e->codec->bit_rate=rate;return 0; }
int la_ffmpeg_state(void *p,uint32_t *requested,uint32_t *accepted,uint32_t *limit) {MacEncoder *e=p;*requested=e->requested;*accepted=0;*limit=0;return 0;}
int la_ffmpeg_metrics(void *p,uint64_t *frames,uint64_t *prep,uint64_t *send,uint64_t *receive) {MacEncoder *e=p;*frames=e->frames;*prep=e->prep_us;*send=e->send_us;*receive=e->receive_us;return 0;}
