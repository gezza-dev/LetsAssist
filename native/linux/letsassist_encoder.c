/* Linux FFmpeg ABI adapter. Session framing, codec fallback, queue pressure,
   frame selection and adaptation stay in the existing Pascal pipeline. */
#include "../../src/video/ffmpeg/letsassist_ffmpeg.h"
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/opt.h>
#include <libavutil/time.h>
#include <libswscale/swscale.h>
#include <fenv.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

typedef struct {
    AVCodecContext *codec;
    AVFrame *frame,*upload;
    AVPacket *packet;
    struct SwsContext *scale;
    int software;
    uint32_t requested;
    uint64_t frames,prepare_us,send_us,receive_us;
    char error[512];
} LinuxEncoder;

static int fail(LinuxEncoder *e,int code,const char *operation) {
    char text[128];av_strerror(code,text,sizeof(text));
    snprintf(e->error,sizeof(e->error),"%s: %s",operation,text);return -1;
}
static void close_encoder(void *handle) {
    LinuxEncoder *e=handle;if(!e)return;
    avcodec_free_context(&e->codec);av_frame_free(&e->frame);
    av_frame_free(&e->upload);av_packet_free(&e->packet);
    sws_freeContext(e->scale);free(e);
}
static int open_encoder(int software,uint32_t codec,uint32_t w,uint32_t h,
    uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t capacity) {
    if(!out || !error || !capacity)return -1;
    *out=NULL;
    if(codec>1 || (software && codec) || !w || !h || (w&1) || (h&1) ||
       w>8192 || h>8192 || (uint64_t)w*h>33554432 || !fn || !fd || !rate) {
        snprintf(error,capacity,"Invalid Linux encoder configuration");return -1;
    }
    LinuxEncoder *e=calloc(1,sizeof(*e));
    if(!e){snprintf(error,capacity,"Encoder allocation failed");return -1;}
    e->software=software;e->requested=rate;
    const AVCodec *c=avcodec_find_encoder_by_name(software?"libx264":(codec?"hevc_vaapi":"h264_vaapi"));
    int status=AVERROR(ENOMEM);const char *operation="Encoder allocation";
    if(!c){status=AVERROR_ENCODER_NOT_FOUND;goto failed;}
    e->codec=avcodec_alloc_context3(c);e->frame=av_frame_alloc();e->packet=av_packet_alloc();
    if(!e->codec || !e->frame || !e->packet)goto failed;
    AVCodecContext *v=e->codec;
    v->width=w;v->height=h;v->pix_fmt=software?AV_PIX_FMT_YUV420P:AV_PIX_FMT_VAAPI;
    v->time_base=(AVRational){1,1000};v->framerate=(AVRational){fn,fd};
    v->bit_rate=rate;v->rc_max_rate=rate;v->rc_buffer_size=rate;
    v->gop_size=INT_MAX;v->keyint_min=INT_MAX;v->max_b_frames=0;
    v->flags|=AV_CODEC_FLAG_LOW_DELAY;v->thread_count=software?4:1;
    v->colorspace=AVCOL_SPC_SMPTE170M;v->color_range=AVCOL_RANGE_MPEG;
    v->color_primaries=AVCOL_PRI_BT709;v->color_trc=AVCOL_TRC_IEC61966_2_1;
    AVDictionary *options=NULL;
    if(software) {
        av_dict_set(&options,"preset","ultrafast",0);
        av_dict_set(&options,"tune","zerolatency",0);
        av_dict_set(&options,"forced-idr","1",0);
        av_dict_set(&options,"x264-params","repeat-headers=1:annexb=1:bframes=0:rc-lookahead=0:scenecut=0",0);
    } else {
        operation="Open VAAPI device";
        status=av_hwdevice_ctx_create(&v->hw_device_ctx,AV_HWDEVICE_TYPE_VAAPI,NULL,NULL,0);
        if(status<0)goto failed;
        v->hw_frames_ctx=av_hwframe_ctx_alloc(v->hw_device_ctx);
        if(!v->hw_frames_ctx){status=AVERROR(ENOMEM);goto failed;}
        AVHWFramesContext *frames=(AVHWFramesContext *)v->hw_frames_ctx->data;
        frames->format=AV_PIX_FMT_VAAPI;frames->sw_format=AV_PIX_FMT_NV12;
        frames->width=w;frames->height=h;frames->initial_pool_size=4;
        operation="Initialize VAAPI frames";status=av_hwframe_ctx_init(v->hw_frames_ctx);
        if(status<0)goto failed;
        e->upload=av_frame_alloc();if(!e->upload){status=AVERROR(ENOMEM);goto failed;}
        av_dict_set(&options,"async_depth","1",0);
    }
    operation="Open encoder";status=avcodec_open2(v,c,&options);av_dict_free(&options);
    if(status<0)goto failed;
    e->frame->format=software?AV_PIX_FMT_YUV420P:AV_PIX_FMT_NV12;
    e->frame->width=w;e->frame->height=h;
    e->frame->colorspace=v->colorspace;e->frame->color_range=v->color_range;
    e->frame->color_primaries=v->color_primaries;e->frame->color_trc=v->color_trc;
    operation="Allocate input frame";status=av_frame_get_buffer(e->frame,32);
    if(status<0)goto failed;
    *out=e;return 0;
failed:
    fail(e,status,operation);snprintf(error,capacity,"%s",e->error);close_encoder(e);return -1;
}
static int submit(LinuxEncoder *e,const uint8_t *data,uint64_t bytes,uint32_t stride,
    int64_t pts,uint32_t key,int nv12) {
    AVFrame *f=e->frame;
    if(!data || stride<(uint32_t)f->width*(nv12?1:4) || stride>INT_MAX ||
       bytes<(uint64_t)stride*f->height*(nv12?3:4)/(nv12?2:4))
        return fail(e,AVERROR(EINVAL),"Invalid frame storage");
    int64_t started=av_gettime_relative();
    int status=av_frame_make_writable(f);if(status<0)return fail(e,status,"Prepare input");
    const uint8_t *source[4]={data,nv12?data+(uint64_t)stride*f->height:NULL,NULL,NULL};
    int lines[4]={stride,nv12?(int)stride:0,0,0};
    e->scale=sws_getCachedContext(e->scale,f->width,f->height,nv12?AV_PIX_FMT_NV12:AV_PIX_FMT_BGRA,
        f->width,f->height,f->format,SWS_BILINEAR,NULL,NULL,NULL);
    if(!e->scale)return fail(e,AVERROR(ENOMEM),"Input color conversion");
    const int *matrix=sws_getCoefficients(SWS_CS_ITU601);
    sws_setColorspaceDetails(e->scale,matrix,nv12?0:1,matrix,0,0,1<<16,1<<16);
    status=sws_scale(e->scale,source,lines,0,f->height,f->data,f->linesize);
    if(status!=f->height)return fail(e,AVERROR(EINVAL),"Convert input");
    f->pts=pts;f->pict_type=key?AV_PICTURE_TYPE_I:AV_PICTURE_TYPE_NONE;
    AVFrame *input=f;
    if(!e->software) {
        av_frame_unref(e->upload);
        status=av_hwframe_get_buffer(e->codec->hw_frames_ctx,e->upload,0);
        if(status<0)return fail(e,status,"Allocate VAAPI input");
        status=av_hwframe_transfer_data(e->upload,f,0);
        if(status<0)return fail(e,status,"Upload VAAPI input");
        status=av_frame_copy_props(e->upload,f);
        if(status<0)return fail(e,status,"Copy input metadata");
        input=e->upload;
    }
    int64_t ready=av_gettime_relative();e->prepare_us+=ready-started;
    status=avcodec_send_frame(e->codec,input);e->send_us+=av_gettime_relative()-ready;
    if(status==AVERROR(EAGAIN))return 1;
    if(status<0)return fail(e,status,"Encode frame");
    e->frames++;return 0;
}
static int receive_packet(LinuxEncoder *e,const uint8_t **data,uint32_t *bytes,int64_t *pts,uint32_t *key) {
    av_packet_unref(e->packet);int64_t started=av_gettime_relative();
    int status=avcodec_receive_packet(e->codec,e->packet);e->receive_us+=av_gettime_relative()-started;
    if(status==AVERROR(EAGAIN))return 1;
    if(status==AVERROR_EOF)return 2;
    if(status<0)return fail(e,status,"Receive packet");
    *data=e->packet->data;*bytes=e->packet->size;*pts=e->packet->pts;
    *key=(e->packet->flags&AV_PKT_FLAG_KEY)!=0;return 0;
}
#define NATIVE_RETURN(call) do { fenv_t saved;feholdexcept(&saved);int result=(call);fesetenv(&saved);return result; } while(0)
uint32_t la_ffmpeg_abi(void){return 3;}
const char *la_ffmpeg_error(void *p){return ((LinuxEncoder *)p)->error;}
const char *la_ffmpeg_encoder_name(void *p){return ((LinuxEncoder *)p)->codec->codec->name;}
void la_ffmpeg_close(void *p){fenv_t saved;feholdexcept(&saved);close_encoder(p);fesetenv(&saved);}
int la_ffmpeg_open_x264(uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t capacity){NATIVE_RETURN(open_encoder(1,0,w,h,fn,fd,rate,out,error,capacity));}
int la_ffmpeg_open_codec(uint32_t codec,void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t capacity){
    if(device){if(error && capacity)snprintf(error,capacity,"Linux encoder does not accept a foreign GPU device");if(out)*out=NULL;return -1;}
    NATIVE_RETURN(open_encoder(0,codec,w,h,fn,fd,rate,out,error,capacity));
}
int la_ffmpeg_open(uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t capacity){return la_ffmpeg_open_codec(0,NULL,w,h,fn,fd,rate,out,error,capacity);}
int la_ffmpeg_send(void *p,const uint8_t *data,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key){NATIVE_RETURN(submit(p,data,bytes,stride,pts,key,0));}
int la_ffmpeg_send_nv12(void *p,const uint8_t *data,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key){NATIVE_RETURN(submit(p,data,bytes,stride,pts,key,1));}
int la_ffmpeg_receive(void *p,const uint8_t **data,uint32_t *bytes,int64_t *pts,uint32_t *key){NATIVE_RETURN(receive_packet(p,data,bytes,pts,key));}
int la_ffmpeg_drain(void *p){NATIVE_RETURN(avcodec_send_frame(((LinuxEncoder *)p)->codec,NULL));}
int la_ffmpeg_bitrate(void *p,uint32_t rate){
    LinuxEncoder *e=p;if(!rate)return -1;
    /* Pinned VAAPI supports initialization-time RC only. Shared recovery
       reopens the backend and orders its new headers/keyframe on the wire. */
    if(!e->software)return rate==e->requested?0:-2;
    e->codec->bit_rate=rate;e->codec->rc_max_rate=rate;e->codec->rc_buffer_size=rate;
    e->requested=rate;return 0;
}
int la_ffmpeg_state(void *p,uint32_t *requested,uint32_t *accepted,uint32_t *limit){
    LinuxEncoder *e=p;*requested=e->requested;*accepted=e->codec->bit_rate;*limit=e->codec->rc_max_rate;return 0;
}
int la_ffmpeg_metrics(void *p,uint64_t *frames,uint64_t *prepare,uint64_t *send,uint64_t *receive){
    LinuxEncoder *e=p;*frames=e->frames;*prepare=e->prepare_us;*send=e->send_us;*receive=e->receive_us;return 0;
}
int la_ffmpeg_low_power(void *p){(void)p;return -1;}
uint32_t la_ffmpeg_software_codecs(void){return avcodec_find_encoder_by_name("libx264")?1:0;}
static uint32_t probe_encoder(uint32_t codec,char *error,uint32_t capacity){
    void *handle=NULL;
    int status=la_ffmpeg_open_codec(codec,NULL,640,360,30,1,2000000,&handle,error,capacity);
    if(status)return 0;
    la_ffmpeg_close(handle);return 1;
}
uint32_t la_ffmpeg_probe_hevc(char *error,uint32_t capacity){return probe_encoder(1,error,capacity);}
uint32_t la_ffmpeg_probe_h264(char *error,uint32_t capacity){return probe_encoder(0,error,capacity);}
