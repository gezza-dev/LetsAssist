/* Linux FFmpeg decoders. VAAPI surfaces can also be presented via DMA-BUF. */
#define LA_HW_PIXEL_FORMAT AV_PIX_FMT_VAAPI
#define LA_HW_DEVICE_TYPE AV_HWDEVICE_TYPE_VAAPI
#define LA_HW_LABEL "VAAPI"
#define LA_VIDEO_ABI la_linux_video_abi
#define LA_VIDEO_ERROR la_linux_video_error
#define LA_VIDEO_OPEN la_linux_video_open
#define LA_VIDEO_CLOSE la_linux_video_close
#define LA_VIDEO_SEND la_linux_video_send
#define LA_VIDEO_DRAIN la_linux_video_drain
#define LA_VIDEO_RECEIVE la_linux_video_receive
#include "../common/letsassist_ffmpeg_decoder.inc"

int la_linux_video_open_nvdec(uint32_t codec,uint32_t width,uint32_t height,
    void **out,char *error,uint32_t capacity) {
    fenv_t saved;feholdexcept(&saved);
    int r=video_open(codec,width,height,AV_HWDEVICE_TYPE_CUDA,AV_PIX_FMT_CUDA,out,error,capacity);
    fesetenv(&saved);return r;
}
int la_linux_video_decoder_hardware(void *handle) {
    Decoder *d=handle;
    if(!d->prefer_hw) return 0;
    return d->hardware ? 1 : -1;
}

/* A retained decoded VAAPI frame can be imported by EGL without readback.
 * Materialize remains available for unsupported renderer/device combinations. */
#include "letsassist_gpu_surface.h"
#include <libavutil/hwcontext_vaapi.h>
#include <pthread.h>
#include <stdatomic.h>
#include <unistd.h>
typedef struct {
    atomic_uint references;
    pthread_mutex_t lock;
    AVFrame *frame,*cpu;
    struct SwsContext *scale;
    uint8_t *pixels;size_t capacity;
    int exported;
    VADRMPRIMESurfaceDescriptor drm;
} LinuxGpuSurface;
void la_linux_video_surface_retain(void *surface){LinuxGpuSurface *s=surface;atomic_fetch_add(&s->references,1);}
void la_linux_video_surface_release(void *surface){
    LinuxGpuSurface *s=surface;if(atomic_fetch_sub(&s->references,1)!=1)return;
    fenv_t saved;feholdexcept(&saved);
    if(s->exported)for(uint32_t i=0;i<s->drm.num_objects;i++)close(s->drm.objects[i].fd);
    av_frame_free(&s->frame);av_frame_free(&s->cpu);sws_freeContext(s->scale);av_free(s->pixels);
    pthread_mutex_destroy(&s->lock);free(s);fesetenv(&saved);
}
void *la_linux_video_surface_buffer(void *surface){return surface;}
static int receive_surface(void *handle,void **surface,uint8_t **pixels,uint32_t *w,uint32_t *h,uint32_t *stride,int64_t *pts,uint32_t *hardware){
    Decoder *d=handle;*surface=NULL;*pixels=NULL;
    av_frame_unref(d->frame);av_frame_unref(d->cpu);
    int r=avcodec_receive_frame(d->codec,d->frame);
    if(r==AVERROR(EAGAIN)||r==AVERROR_EOF)return 0;
    if(r<0)return fail(d,r,"Receive GPU frame");
    // CUDA frames must be read back. Only VAAPI frames can enter the
    // DMA-BUF/EGL path, which interprets FFmpeg's frame as a VAAPI surface.
    if(d->frame->format!=AV_PIX_FMT_VAAPI)return video_convert(d,pixels,w,h,stride,pts,hardware);
    d->hardware=1;
    LinuxGpuSurface *s=calloc(1,sizeof(*s));if(!s)return fail(d,AVERROR(ENOMEM),"GPU frame lease");
    atomic_init(&s->references,1);pthread_mutex_init(&s->lock,NULL);
    s->frame=av_frame_clone(d->frame);s->cpu=av_frame_alloc();
    if(!s->frame||!s->cpu){la_linux_video_surface_release(s);return fail(d,AVERROR(ENOMEM),"GPU frame reference");}
    *surface=s;*w=d->frame->width;*h=d->frame->height;*stride=0;*pts=d->frame->best_effort_timestamp;*hardware=1;return 1;
}
int la_linux_video_receive_surface(void *handle,void **surface,uint8_t **pixels,uint32_t *w,uint32_t *h,uint32_t *stride,int64_t *pts,uint32_t *hardware){
    fenv_t saved;feholdexcept(&saved);int r=receive_surface(handle,surface,pixels,w,h,stride,pts,hardware);fesetenv(&saved);return r;
}
int la_linux_video_surface_materialize(void *surface,uint8_t **pixels,uint32_t *stride){
    LinuxGpuSurface *s=surface;pthread_mutex_lock(&s->lock);
    Decoder compatibility={.frame=s->frame,.cpu=s->cpu,.scale=s->scale,.pixels=s->pixels,.capacity=s->capacity};
    uint32_t w,h,hardware;int64_t pts;fenv_t saved;feholdexcept(&saved);
    int r=video_convert(&compatibility,pixels,&w,&h,stride,&pts,&hardware);fesetenv(&saved);
    s->scale=compatibility.scale;s->pixels=compatibility.pixels;s->capacity=compatibility.capacity;
    pthread_mutex_unlock(&s->lock);return r;
}
int la_linux_video_surface_export(void *surface,VADRMPRIMESurfaceDescriptor *descriptor,int *matrix,int *full,uint32_t *visible_width,uint32_t *visible_height){
    LinuxGpuSurface *s=surface;pthread_mutex_lock(&s->lock);int result=0;
    if(!s->exported){
        AVHWFramesContext *frames=(AVHWFramesContext *)s->frame->hw_frames_ctx->data;
        AVVAAPIDeviceContext *device=(AVVAAPIDeviceContext *)frames->device_ctx->hwctx;
        VASurfaceID id=(VASurfaceID)(uintptr_t)s->frame->data[3];
        if(vaSyncSurface(device->display,id)!=VA_STATUS_SUCCESS)goto done;
        if(vaExportSurfaceHandle(device->display,id,VA_SURFACE_ATTRIB_MEM_TYPE_DRM_PRIME_2,
            VA_EXPORT_SURFACE_READ_ONLY|VA_EXPORT_SURFACE_SEPARATE_LAYERS,&s->drm)!=VA_STATUS_SUCCESS)goto done;
        s->exported=1;
    }
    *visible_width=s->frame->width;*visible_height=s->frame->height;
    *descriptor=s->drm;*matrix=s->frame->colorspace==AVCOL_SPC_BT709?709:601;
    *full=s->frame->color_range==AVCOL_RANGE_JPEG;result=1;
done:
    pthread_mutex_unlock(&s->lock);return result;
}
