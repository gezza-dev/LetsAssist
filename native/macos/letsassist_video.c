/* VideoToolbox adapter around the shared FFmpeg decoder and CPU readback. */
#include "letsassist_gpu_video.h"
#include <libavcodec/videotoolbox.h>
#include <libavutil/hwcontext_videotoolbox.h>
#define LA_HW_PIXEL_FORMAT AV_PIX_FMT_VIDEOTOOLBOX
#define LA_HW_DEVICE_TYPE AV_HWDEVICE_TYPE_VIDEOTOOLBOX
#define LA_HW_LABEL "VideoToolbox"
#define LA_VIDEO_ABI la_mac_video_abi
#define LA_VIDEO_ERROR la_mac_video_error
#define LA_VIDEO_OPEN la_mac_video_open
#define LA_VIDEO_CLOSE la_mac_video_close
#define LA_VIDEO_SEND la_mac_video_send
#define LA_VIDEO_DRAIN la_mac_video_drain
#define LA_VIDEO_RECEIVE la_mac_video_receive
#include "../common/letsassist_ffmpeg_decoder.inc"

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
