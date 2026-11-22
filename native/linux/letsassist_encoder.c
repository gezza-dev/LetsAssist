/* Linux FFmpeg ABI adapter for NVENC, VAAPI and software H.264. */
#include "../ffmpeg/letsassist_ffmpeg.h"
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_vaapi.h>
#include <libavutil/opt.h>
#include <libavutil/time.h>
#include <libswscale/swscale.h>
#include <libdrm/drm_fourcc.h>
#include <va/va_drmcommon.h>
#include <va/va_vpp.h>
#include <errno.h>
#include <fenv.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include "letsassist_dmabuf.h"

typedef enum {
    ENCODER_X264,
    ENCODER_VAAPI,
    ENCODER_NVENC,
} EncoderBackend;

typedef struct {
    AVCodecContext *codec;
    AVFrame *frame,*surface,*mapped;
    AVPacket *packet;
    struct SwsContext *scale;
    VADisplay display;
    VAConfigID vpp_config;
    VAContextID vpp;
    EncoderBackend backend;
    int direct_map_unavailable;
    int has_surface;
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
    if(e->vpp!=VA_INVALID_ID)vaDestroyContext(e->display,e->vpp);
    if(e->vpp_config!=VA_INVALID_ID)vaDestroyConfig(e->display,e->vpp_config);
    avcodec_free_context(&e->codec);av_frame_free(&e->frame);
    av_frame_free(&e->mapped);av_frame_free(&e->surface);av_packet_free(&e->packet);
    sws_freeContext(e->scale);free(e);
}
static int open_encoder(EncoderBackend backend,uint32_t codec,uint32_t w,uint32_t h,
    uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t capacity) {
    if(!out || !error || !capacity)return -1;
    *out=NULL;
    const int software=backend==ENCODER_X264;
    if(codec>1 || (software && codec) || !w || !h || (w&1) || (h&1) ||
       w>8192 || h>8192 || (uint64_t)w*h>33554432 || !fn || !fd || !rate) {
        snprintf(error,capacity,"Invalid Linux encoder configuration");return -1;
    }
    LinuxEncoder *e=calloc(1,sizeof(*e));
    if(!e){snprintf(error,capacity,"Encoder allocation failed");return -1;}
    e->backend=backend;e->requested=rate;
    e->vpp_config=e->vpp=VA_INVALID_ID;
    const char *name="libx264";
    if(backend==ENCODER_VAAPI)name=codec?"hevc_vaapi":"h264_vaapi";
    if(backend==ENCODER_NVENC)name=codec?"hevc_nvenc":"h264_nvenc";
    const AVCodec *c=avcodec_find_encoder_by_name(name);
    int status=AVERROR(ENOMEM);const char *operation="Encoder allocation";
    if(!c){status=AVERROR_ENCODER_NOT_FOUND;goto failed;}
    e->codec=avcodec_alloc_context3(c);e->frame=av_frame_alloc();e->packet=av_packet_alloc();
    if(!e->codec || !e->frame || !e->packet)goto failed;
    AVCodecContext *v=e->codec;
    const enum AVPixelFormat memory_format=software?AV_PIX_FMT_YUV420P:AV_PIX_FMT_NV12;
    v->width=w;v->height=h;v->pix_fmt=backend==ENCODER_VAAPI?AV_PIX_FMT_VAAPI:memory_format;
    v->time_base=(AVRational){1,1000};v->framerate=(AVRational){fn,fd};
    v->bit_rate=rate;v->rc_max_rate=rate;v->rc_buffer_size=rate;
    v->gop_size=backend==ENCODER_NVENC?1800:INT_MAX;
    v->keyint_min=v->gop_size;v->max_b_frames=0;
    v->flags|=AV_CODEC_FLAG_LOW_DELAY;v->thread_count=software?4:1;
    v->colorspace=AVCOL_SPC_SMPTE170M;v->color_range=AVCOL_RANGE_MPEG;
    v->color_primaries=AVCOL_PRI_BT709;v->color_trc=AVCOL_TRC_IEC61966_2_1;
    AVDictionary *options=NULL;
    if(software) {
        av_dict_set(&options,"preset","ultrafast",0);
        av_dict_set(&options,"tune","zerolatency",0);
        av_dict_set(&options,"forced-idr","1",0);
        av_dict_set(&options,"x264-params","repeat-headers=1:annexb=1:bframes=0:rc-lookahead=0:scenecut=0",0);
    } else if(backend==ENCODER_NVENC) {
        av_dict_set(&options,"profile",codec?"main":"high",0);
        av_dict_set(&options,"preset","p1",0);
        av_dict_set(&options,"tune","ull",0);
        av_dict_set(&options,"rc","cbr",0);
        av_dict_set(&options,"zerolatency","1",0);
        av_dict_set(&options,"rc-lookahead","0",0);
        av_dict_set(&options,"delay","0",0);
        av_dict_set(&options,"forced-idr","1",0);
    } else {
        operation="Open VAAPI device";
        status=av_hwdevice_ctx_create(&v->hw_device_ctx,AV_HWDEVICE_TYPE_VAAPI,NULL,NULL,0);
        if(status<0)goto failed;
        AVHWDeviceContext *device=(AVHWDeviceContext *)v->hw_device_ctx->data;
        e->display=((AVVAAPIDeviceContext *)device->hwctx)->display;
        v->hw_frames_ctx=av_hwframe_ctx_alloc(v->hw_device_ctx);
        if(!v->hw_frames_ctx){status=AVERROR(ENOMEM);goto failed;}
        AVHWFramesContext *frames=(AVHWFramesContext *)v->hw_frames_ctx->data;
        frames->format=AV_PIX_FMT_VAAPI;frames->sw_format=AV_PIX_FMT_NV12;
        frames->width=w;frames->height=h;frames->initial_pool_size=4;
        operation="Initialize VAAPI frames";status=av_hwframe_ctx_init(v->hw_frames_ctx);
        if(status<0)goto failed;
        e->surface=av_frame_alloc();
        e->mapped=av_frame_alloc();
        if(!e->surface || !e->mapped){status=AVERROR(ENOMEM);goto failed;}
        av_dict_set(&options,"async_depth","1",0);
    }
    operation="Open encoder";status=avcodec_open2(v,c,&options);av_dict_free(&options);
    if(status<0)goto failed;
    e->frame->format=memory_format;
    e->frame->width=w;e->frame->height=h;
    *out=e;return 0;
failed:
    fail(e,status,operation);snprintf(error,capacity,"%s",e->error);close_encoder(e);return -1;
}

static int send_picture(LinuxEncoder *e, AVFrame *input, int64_t started, int64_t pts, uint32_t key) {
    input->pts=pts;input->pict_type=key?AV_PICTURE_TYPE_I:AV_PICTURE_TYPE_NONE;
    input->colorspace=e->codec->colorspace;input->color_range=e->codec->color_range;
    input->color_primaries=e->codec->color_primaries;input->color_trc=e->codec->color_trc;
    int64_t ready=av_gettime_relative();e->prepare_us+=ready-started;
    int status=avcodec_send_frame(e->codec,input);e->send_us+=av_gettime_relative()-ready;
    if(status==AVERROR(EAGAIN))return 1;
    if(status<0)return fail(e,status,"Encode frame");
    e->frames++;return 0;
}

static uint32_t va_fourcc(uint32_t drm) {
    switch(drm) {
    case DRM_FORMAT_ARGB8888:return VA_FOURCC_BGRA;
    case DRM_FORMAT_XRGB8888:return VA_FOURCC_BGRX;
    case DRM_FORMAT_ABGR8888:return VA_FOURCC_RGBA;
    case DRM_FORMAT_XBGR8888:return VA_FOURCC_RGBX;
    default:return 0;
    }
}

static int open_vpp(LinuxEncoder *e) {
    if(e->vpp!=VA_INVALID_ID)return 1;
    VAStatus status=vaCreateConfig(e->display,VAProfileNone,VAEntrypointVideoProc,NULL,0,&e->vpp_config);
    if(status!=VA_STATUS_SUCCESS)return 0;
    status=vaCreateContext(e->display,e->vpp_config,e->codec->width,e->codec->height,VA_PROGRESSIVE,NULL,0,&e->vpp);
    if(status==VA_STATUS_SUCCESS)return 1;
    vaDestroyConfig(e->display,e->vpp_config);
    e->vpp_config=e->vpp=VA_INVALID_ID;
    return 0;
}

static VAStatus import_rgb(VADisplay display, const LADmaBuf *frame, uint32_t fourcc, VASurfaceID *surface) {
    VADRMPRIMESurfaceDescriptor desc={
        .fourcc=fourcc,.width=frame->width,.height=frame->height,.num_objects=1,.num_layers=1,
        .objects={{.fd=frame->fd,.size=frame->size,.drm_format_modifier=frame->modifier}},
        .layers={{.drm_format=frame->fourcc,.num_planes=1,.offset={frame->offset},.pitch={frame->stride}}},
    };
    VASurfaceAttrib attributes[]={
        {.type=VASurfaceAttribPixelFormat,.flags=VA_SURFACE_ATTRIB_SETTABLE,
         .value={.type=VAGenericValueTypeInteger,.value.i=fourcc}},
        {.type=VASurfaceAttribMemoryType,.flags=VA_SURFACE_ATTRIB_SETTABLE,
         .value={.type=VAGenericValueTypeInteger,.value.i=VA_SURFACE_ATTRIB_MEM_TYPE_DRM_PRIME_2}},
        {.type=VASurfaceAttribExternalBufferDescriptor,.flags=VA_SURFACE_ATTRIB_SETTABLE,
         .value={.type=VAGenericValueTypePointer,.value.p=&desc}},
    };
    return vaCreateSurfaces(display,VA_RT_FORMAT_RGB32,frame->width,frame->height,surface,1,attributes,3);
}

static int convert_dma(LinuxEncoder *e, VASurfaceID source, VASurfaceID destination,
    uint32_t width,uint32_t height) {
    VARectangle input={0,0,width,height},output={0,0,e->codec->width,e->codec->height};
    VAProcPipelineParameterBuffer params={
        .surface=source,.surface_region=&input,.output_region=&output,
        .surface_color_standard=VAProcColorStandardSRGB,
        .output_color_standard=VAProcColorStandardBT601,
        .input_color_properties={.color_range=VA_SOURCE_RANGE_FULL},
        .output_color_properties={.color_range=VA_SOURCE_RANGE_REDUCED},
    };
    VABufferID buffer;
    VAStatus status=vaCreateBuffer(e->display,e->vpp,VAProcPipelineParameterBufferType,sizeof(params),1,&params,&buffer);
    if(status!=VA_STATUS_SUCCESS)return 0;
    status=vaBeginPicture(e->display,e->vpp,destination);
    if(status==VA_STATUS_SUCCESS) {
        status=vaRenderPicture(e->display,e->vpp,&buffer,1);
        VAStatus end=vaEndPicture(e->display,e->vpp);
        // Returning the PipeWire lease allows the producer to overwrite it.
        // Synchronize the VPP read before that can happen.
        VAStatus sync=vaSyncSurface(e->display,destination);
        if(status==VA_STATUS_SUCCESS)status=end==VA_STATUS_SUCCESS?sync:end;
    }
    vaDestroyBuffer(e->display,buffer);
    return status==VA_STATUS_SUCCESS;
}

static void wait_dmabuf_ready(int fd) {
    if(fd<0)return;
    struct pollfd pfd={.fd=fd,.events=POLLIN};
    int rc;
    do {
        rc=poll(&pfd,1,50);
    } while(rc<0 && errno==EINTR);
}

static int resend_surface_at(LinuxEncoder *e, int64_t started, int64_t pts, uint32_t key) {
    if(!e || e->backend!=ENCODER_VAAPI || !e->has_surface || !e->surface || !e->surface->buf[0])
        return LA_DMABUF_UNSUPPORTED;
    AVFrame *ref=av_frame_alloc();
    if(!ref)return fail(e,AVERROR(ENOMEM),"Allocate retained frame");
    int status=av_frame_ref(ref,e->surface);
    if(status<0){av_frame_free(&ref);return fail(e,status,"Reference retained surface");}
    int rc=send_picture(e,ref,started,pts,key);
    av_frame_free(&ref);
    return rc;
}

static int snapshot_nv12(LinuxEncoder *e, uint8_t *dst, uint64_t bytes, uint32_t *out_w, uint32_t *out_h) {
    if(!e || e->backend!=ENCODER_VAAPI || !e->has_surface || !e->surface || !e->surface->buf[0])return -1;
    uint32_t w=(uint32_t)e->codec->width,h=(uint32_t)e->codec->height;
    uint32_t stride=(w+1)&~1u,uv_h=(h+1)/2;
    uint64_t needed=(uint64_t)stride*(h+uv_h);
    if(out_w)*out_w=w;
    if(out_h)*out_h=h;
    if(!dst || bytes<needed)return -2;
    AVFrame *tmp=av_frame_alloc();
    if(!tmp)return -1;
    tmp->format=AV_PIX_FMT_NV12;
    int status=av_hwframe_transfer_data(tmp,e->surface,0);
    if(status<0 || tmp->format!=AV_PIX_FMT_NV12 || !tmp->data[0] || !tmp->data[1]){
        av_frame_free(&tmp);return -1;
    }
    for(uint32_t y=0;y<h;y++)memcpy(dst+(size_t)y*stride,tmp->data[0]+(size_t)y*tmp->linesize[0],w);
    for(uint32_t y=0;y<uv_h;y++)memcpy(dst+(size_t)(h+y)*stride,tmp->data[1]+(size_t)y*tmp->linesize[1],stride);
    av_frame_free(&tmp);
    return 0;
}

static int submit_dmabuf(LinuxEncoder *e, const LADmaBuf *frame, int64_t pts, uint32_t key) {
    const uint32_t fourcc=frame?va_fourcc(frame->fourcc):0;
    if(e->backend!=ENCODER_VAAPI || !fourcc || frame->fd<0 || frame->modifier!=DRM_FORMAT_MOD_LINEAR ||
       frame->width<2 || frame->height<2 || frame->width>UINT16_MAX || frame->height>UINT16_MAX ||
       !open_vpp(e))return LA_DMABUF_UNSUPPORTED;
    int64_t started=av_gettime_relative();
    /* Wait for compositor GPU writes (e.g. KWin glFlush() on Intel xe) before VPP reads. */
    wait_dmabuf_ready(frame->fd);
    VASurfaceID source;
    if(import_rgb(e->display,frame,fourcc,&source)!=VA_STATUS_SUCCESS)return LA_DMABUF_UNSUPPORTED;
    e->has_surface=0;
    av_frame_unref(e->surface);
    int status=av_hwframe_get_buffer(e->codec->hw_frames_ctx,e->surface,0);
    int converted=status>=0 && convert_dma(e,source,(VASurfaceID)(uintptr_t)e->surface->data[3],
        frame->width&~1u,frame->height&~1u);
    vaDestroySurfaces(e->display,&source,1);
    if(!converted){av_frame_unref(e->surface);return LA_DMABUF_UNSUPPORTED;}
    e->has_surface=1;
    return resend_surface_at(e,started,pts,key);
}

static int submit(LinuxEncoder *e,const uint8_t *data,uint64_t bytes,uint32_t stride,
    uint32_t src_width,uint32_t src_height,int64_t pts,uint32_t key,int nv12) {
    int width=e->codec->width,height=e->codec->height;
    if(!data || !src_width || !src_height || src_width>8192 || src_height>8192 ||
       stride<(nv12?((src_width+1)&~1u):src_width*4) || stride>INT_MAX ||
       bytes<(uint64_t)stride*(src_height+(nv12?(src_height+1)/2:0)))
        return fail(e,AVERROR(EINVAL),"Invalid frame storage");
    e->has_surface=0;
    int64_t started=av_gettime_relative();
    AVFrame *pixels=e->frame;
    const int vaapi=e->backend==ENCODER_VAAPI;
    int status;
    if(vaapi) {
        av_frame_unref(e->surface);
        status=av_hwframe_get_buffer(e->codec->hw_frames_ctx,e->surface,0);
        if(status<0)return fail(e,status,"Allocate VAAPI input");
        if(!e->direct_map_unavailable) {
            e->mapped->format=AV_PIX_FMT_NV12;
            status=av_hwframe_map(e->mapped,e->surface,
                AV_HWFRAME_MAP_WRITE|AV_HWFRAME_MAP_OVERWRITE|AV_HWFRAME_MAP_DIRECT);
            if(status>=0) {
                pixels=e->mapped;
            } else {
                av_frame_unref(e->mapped);
                e->direct_map_unavailable=1;
            }
        }
    }
    if(pixels==e->frame) {
        status=pixels->buf[0]?av_frame_make_writable(pixels):av_frame_get_buffer(pixels,32);
        if(status<0)return fail(e,status,"Prepare input");
    }
    const uint8_t *source[4]={data,nv12?data+(uint64_t)stride*src_height:NULL,NULL,NULL};
    int lines[4]={stride,nv12?(int)stride:0,0,0};
    e->scale=sws_getCachedContext(e->scale,src_width,src_height,nv12?AV_PIX_FMT_NV12:AV_PIX_FMT_BGRA,
        width,height,pixels->format,SWS_BILINEAR,NULL,NULL,NULL);
    status=AVERROR(ENOMEM);
    if(e->scale) {
        const int *matrix=sws_getCoefficients(SWS_CS_ITU601);
        sws_setColorspaceDetails(e->scale,matrix,nv12?0:1,matrix,0,0,1<<16,1<<16);
        status=sws_scale(e->scale,source,lines,0,src_height,pixels->data,pixels->linesize);
    }
    // Unmap before handing the surface to the codec. A direct map writes the
    // converted pixels into the encoder's own surface, with no staging upload.
    if(pixels==e->mapped)av_frame_unref(e->mapped);
    if(status!=height)return fail(e,status<0?status:AVERROR(EINVAL),"Convert input");
    AVFrame *input=vaapi?e->surface:e->frame;
    if(vaapi && pixels==e->frame) {
        status=av_hwframe_transfer_data(input,e->frame,0);
        if(status<0)return fail(e,status,"Upload VAAPI input");
    }
    return send_picture(e,input,started,pts,key);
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
int la_linux_encoder_dmabuf(void *encoder,const LADmaBuf *image,int64_t pts,uint32_t key) {
    NATIVE_RETURN(submit_dmabuf(encoder,image,pts,key));
}
int la_linux_encoder_resend_surface(void *encoder,int64_t pts,uint32_t key) {
    NATIVE_RETURN(resend_surface_at(encoder,av_gettime_relative(),pts,key));
}
int la_linux_encoder_snapshot_nv12(void *encoder,uint8_t *dst,uint64_t bytes,uint32_t *w,uint32_t *h) {
    NATIVE_RETURN(snapshot_nv12(encoder,dst,bytes,w,h));
}

static int dmabuf_available(void) {
    AVBufferRef *device=NULL;
    if(av_hwdevice_ctx_create(&device,AV_HWDEVICE_TYPE_VAAPI,NULL,NULL,0)<0)return 0;
    AVHWDeviceContext *ctx=(AVHWDeviceContext *)device->data;
    VADisplay display=((AVVAAPIDeviceContext *)ctx->hwctx)->display;
    VAConfigID config;
    int available=vaCreateConfig(display,VAProfileNone,VAEntrypointVideoProc,NULL,0,&config)==VA_STATUS_SUCCESS;
    if(available)vaDestroyConfig(display,config);
    av_buffer_unref(&device);
    return available;
}
int la_linux_encoder_dmabuf_available(void) { NATIVE_RETURN(dmabuf_available()); }
uint32_t la_ffmpeg_abi(void){return 3;}
const char *la_ffmpeg_error(void *p){return ((LinuxEncoder *)p)->error;}
const char *la_ffmpeg_encoder_name(void *p){return ((LinuxEncoder *)p)->codec->codec->name;}
void la_ffmpeg_close(void *p){fenv_t saved;feholdexcept(&saved);close_encoder(p);fesetenv(&saved);}
int la_ffmpeg_open_x264(uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t capacity){NATIVE_RETURN(open_encoder(ENCODER_X264,0,w,h,fn,fd,rate,out,error,capacity));}
static int open_hardware_encoder(uint32_t codec,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,
    uint32_t rate,void **out,char *error,uint32_t capacity) {
    if(!out || !error || !capacity)return -1;
    char nvenc_error[256],vaapi_error[256];
    if(!open_encoder(ENCODER_NVENC,codec,w,h,fn,fd,rate,out,nvenc_error,sizeof(nvenc_error)) ||
       !open_encoder(ENCODER_VAAPI,codec,w,h,fn,fd,rate,out,vaapi_error,sizeof(vaapi_error)))return 0;
    snprintf(error,capacity,"NVENC: %s; VAAPI: %s",nvenc_error,vaapi_error);
    return -1;
}
int la_ffmpeg_open_codec(uint32_t codec,void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t capacity){
    if(device){if(error && capacity)snprintf(error,capacity,"Linux encoder does not accept a foreign GPU device");if(out)*out=NULL;return -1;}
    NATIVE_RETURN(open_hardware_encoder(codec,w,h,fn,fd,rate,out,error,capacity));
}
int la_ffmpeg_open(uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,void **out,char *error,uint32_t capacity){return la_ffmpeg_open_codec(0,NULL,w,h,fn,fd,rate,out,error,capacity);}
int la_linux_encoder_send_resized(void *p,const uint8_t *data,uint64_t bytes,uint32_t stride,
    uint32_t width,uint32_t height,int64_t pts,uint32_t key,int nv12) {
    NATIVE_RETURN(submit(p,data,bytes,stride,width,height,pts,key,nv12));
}
int la_ffmpeg_send(void *p,const uint8_t *data,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key){
    LinuxEncoder *e=p;NATIVE_RETURN(submit(e,data,bytes,stride,e->codec->width,e->codec->height,pts,key,0));
}
int la_ffmpeg_send_nv12(void *p,const uint8_t *data,uint64_t bytes,uint32_t stride,int64_t pts,uint32_t key){
    LinuxEncoder *e=p;NATIVE_RETURN(submit(e,data,bytes,stride,e->codec->width,e->codec->height,pts,key,1));
}
int la_ffmpeg_receive(void *p,const uint8_t **data,uint32_t *bytes,int64_t *pts,uint32_t *key){NATIVE_RETURN(receive_packet(p,data,bytes,pts,key));}
int la_ffmpeg_drain(void *p){NATIVE_RETURN(avcodec_send_frame(((LinuxEncoder *)p)->codec,NULL));}
int la_ffmpeg_bitrate(void *p,uint32_t rate){
    LinuxEncoder *e=p;if(!rate)return -1;
    /* Reopen hardware encoders to apply rate changes and let shared recovery
       order their new headers and keyframe on the wire. */
    if(e->backend!=ENCODER_X264)return rate==e->requested?0:-2;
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
