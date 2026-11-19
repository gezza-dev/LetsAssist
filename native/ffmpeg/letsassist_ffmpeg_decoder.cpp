#include "letsassist_ffmpeg.h"
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_d3d11va.h>
}
#include <d3d10.h>
#include <atomic>
#include <cstdio>
#include <memory>
#include <stdexcept>
#include <string>
#include <cstring>
#include <algorithm>
#include <cstdarg>

static thread_local char decoder_detail[512]={};
void la_ffmpeg_initialize_logging();
void la_ffmpeg_decoder_log_line(int level,const char *format,va_list args) {
    if(level>AV_LOG_ERROR)return;
    va_list copy;va_copy(copy,args);size_t n=strlen(decoder_detail);vsnprintf(decoder_detail+n,sizeof(decoder_detail)-n,format,copy);va_end(copy);
}

namespace {
void checked(int r,const char *op) {
    if(r>=0)return;
    char why[128];av_strerror(r,why,sizeof(why));
    throw std::runtime_error(std::string(op)+": "+why+"; "+decoder_detail);
}
struct Counters {std::atomic<uint64_t> gpu{0},cpu{0},readbacks{0};};
struct Picture {
    AVFrame *frame=av_frame_alloc();
    std::shared_ptr<Counters> counts;
    ~Picture(){av_frame_free(&frame);}
};
struct Decoder {
    AVCodecContext *codec=nullptr;
    AVBufferRef *device=nullptr;
    AVPacket *packet=av_packet_alloc();
    std::shared_ptr<Counters> counts=std::make_shared<Counters>();
    char error[512]={};
    uint32_t width=0,height=0;
    bool hardware=false,draining=false;
    ~Decoder(){av_packet_free(&packet);avcodec_free_context(&codec);av_buffer_unref(&device);}
};
template<class F> int guarded(char *error,uint32_t cap,F body) noexcept {
    try {decoder_detail[0]=0;if(error && cap)error[0]=0;return body();}
    catch(const std::exception &e){if(error && cap)snprintf(error,cap,"%s",e.what());}
    catch(...){if(error && cap)snprintf(error,cap,"Unexpected FFmpeg decoder failure");}
    if(error && cap)for(char *p=error;*p;++p)if(*p=='\r' || *p=='\n')*p=' ';
    return -1;
}
AVPixelFormat choose_gpu(AVCodecContext *,const AVPixelFormat *formats) {
    for(auto p=formats;*p!=AV_PIX_FMT_NONE;++p)if(*p==AV_PIX_FMT_D3D11)return *p;
    return AV_PIX_FMT_NONE; // Hardware failure must be visible, never silently software.
}
uint8_t clip(int x){return uint8_t(std::max(0,std::min(255,x)));}
void bgra(const AVFrame *f,uint8_t *dst,uint32_t stride) {
    bool nv=f->format==AV_PIX_FMT_NV12;
    if(!nv && f->format!=AV_PIX_FMT_YUV420P && f->format!=AV_PIX_FMT_YUVJ420P)
        throw std::runtime_error("Unsupported decoded software pixel format");
    bool full=f->color_range==AVCOL_RANGE_JPEG || f->format==AV_PIX_FMT_YUVJ420P;
    bool hd=f->colorspace==AVCOL_SPC_BT709;
    if(f->colorspace!=AVCOL_SPC_UNSPECIFIED && f->colorspace!=AVCOL_SPC_BT470BG &&
       f->colorspace!=AVCOL_SPC_SMPTE170M && !hd)
        throw std::runtime_error("Unsupported decoded color matrix");
    for(int y=0;y<f->height;++y)for(int x=0;x<f->width;++x){
        int yy=f->data[0][y*f->linesize[0]+x];
        int u=f->data[1][(y/2)*f->linesize[1]+(nv?(x/2)*2:x/2)]-128;
        int v=(nv?f->data[1][(y/2)*f->linesize[1]+(x/2)*2+1]:f->data[2][(y/2)*f->linesize[2]+x/2])-128;
        int c=full?256*yy:298*(yy-16);
        int rv=full?(hd?403:359):(hd?459:409);
        int gu=full?(hd?48:88):(hd?55:100);
        int gv=full?(hd?120:183):(hd?136:208);
        int bu=full?(hd?475:454):(hd?541:516);
        auto out=dst+uint64_t(y)*stride+x*4;
        out[0]=clip((c+bu*u+128)>>8);out[1]=clip((c-gu*u-gv*v+128)>>8);
        out[2]=clip((c+rv*v+128)>>8);out[3]=255;
    }
}
}

extern "C" {
LA_EXPORT uint32_t la_ffmpeg_decoder_abi(){return 1;}
LA_EXPORT int la_ffmpeg_decoder_open_codec(uint32_t codec,uint32_t w,uint32_t h,uint32_t gpu,void **out,char *err,uint32_t cap){
    if(out)*out=nullptr;
    return guarded(err,cap,[&]{
        if(!out || !w || !h || w>8192 || h>8192 || gpu>1 || codec>1)throw std::runtime_error("Invalid decoder configuration");
        la_ffmpeg_initialize_logging();
        if(avcodec_version()>>16!=LIBAVCODEC_VERSION_MAJOR ||
           avutil_version()>>16!=LIBAVUTIL_VERSION_MAJOR)throw std::runtime_error("Unsupported FFmpeg ABI");
        auto d=std::make_unique<Decoder>();d->width=w;d->height=h;d->hardware=gpu!=0;
        const AVCodec *c=avcodec_find_decoder(codec?AV_CODEC_ID_HEVC:AV_CODEC_ID_H264);
        if(!c)throw std::runtime_error("Requested FFmpeg video decoder unavailable");
        d->codec=avcodec_alloc_context3(c);
        if(!d->codec || !d->packet)throw std::bad_alloc();
        d->codec->width=w;d->codec->height=h;d->codec->pkt_timebase={1,1000};
        d->codec->flags|=AV_CODEC_FLAG_LOW_DELAY;
        d->codec->thread_count=1; // No frame-thread buffering.
        // FFmpeg can validate the width rounded up to a 64-byte stride.
        // Keep the allocation bound tight while accepting cropped frames from
        // the adaptive encoder. Receive still checks the exact visible size.
        d->codec->max_pixels=uint64_t((w+63)&~63u)*((h+63)&~63u);
        d->codec->err_recognition=AV_EF_CAREFUL|AV_EF_EXPLODE;
        if(gpu){
            bool available=false;
            for(int i=0;;++i){const auto hw=avcodec_get_hw_config(c,i);if(!hw)break;
                if(hw->pix_fmt==AV_PIX_FMT_D3D11 && (hw->methods&AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX))available=true;}
            if(!available)throw std::runtime_error("This FFmpeg library lacks the requested D3D11VA hardware decoder");
            checked(av_hwdevice_ctx_create(&d->device,AV_HWDEVICE_TYPE_D3D11VA,nullptr,nullptr,0),"Create D3D11VA device");
            auto dc=(AVD3D11VADeviceContext*)((AVHWDeviceContext*)d->device->data)->hwctx;
            ID3D10Multithread *guard=nullptr;
            if(FAILED(dc->device_context->QueryInterface(__uuidof(ID3D10Multithread),(void**)&guard)))
                throw std::runtime_error("D3D11 multithread protection unavailable");
            guard->SetMultithreadProtected(TRUE);guard->Release();
            d->codec->hw_device_ctx=av_buffer_ref(d->device);
            if(!d->codec->hw_device_ctx)throw std::bad_alloc();
            d->codec->get_format=choose_gpu;
            d->codec->extra_hw_frames=12; // Bounded presenter/mirror retention.
        }
        checked(avcodec_open2(d->codec,c,nullptr),"Open video decoder");
        *out=d.release();return 0;
    });
}
LA_EXPORT int la_ffmpeg_decoder_open(uint32_t w,uint32_t h,uint32_t gpu,void **out,char *err,uint32_t cap){
    return la_ffmpeg_decoder_open_codec(0,w,h,gpu,out,err,cap);
}
LA_EXPORT uint32_t la_ffmpeg_probe_hevc(char *error,uint32_t cap){
    if(error && cap)error[0]=0;
    uint32_t bits=0;void *handle=nullptr;char detail[512]={};
    if(la_ffmpeg_open_hardware(0,1,nullptr,640,360,30,1,2000000,&handle,detail,sizeof(detail))==0){bits|=1;la_ffmpeg_close(handle);}
    else if(error && cap)snprintf(error,cap,"HEVC encoder: %s",detail);
    if(la_ffmpeg_decoder_open_codec(1,640,360,1,&handle,detail,sizeof(detail))==0){bits|=2;la_ffmpeg_decoder_close(handle);}
    if(la_ffmpeg_decoder_open_codec(1,640,360,0,&handle,detail,sizeof(detail))==0){bits|=4;la_ffmpeg_decoder_close(handle);}
    return bits;
}
LA_EXPORT void la_ffmpeg_decoder_close(void *h){delete static_cast<Decoder*>(h);}
LA_EXPORT const char *la_ffmpeg_decoder_error(void *h){return h?static_cast<Decoder*>(h)->error:"Missing decoder";}
LA_EXPORT int la_ffmpeg_decoder_send(void *h,const uint8_t *data,uint32_t bytes,int64_t pts){
    auto d=static_cast<Decoder*>(h);if(!d)return -1;
    return guarded(d->error,sizeof(d->error),[&]{
        if(d->draining || !data || !bytes || bytes>16777216 || pts<0)throw std::runtime_error("Invalid decoder packet/state");
        av_packet_unref(d->packet);checked(av_new_packet(d->packet,bytes),"Allocate padded packet");
        memcpy(d->packet->data,data,bytes);d->packet->pts=pts;d->packet->dts=pts;
        int r=avcodec_send_packet(d->codec,d->packet);
        av_packet_unref(d->packet);
        if(r==AVERROR(EAGAIN))return 1;
        checked(r,"Decode packet");return 0;
    });
}
LA_EXPORT int la_ffmpeg_decoder_drain(void *h){
    auto d=static_cast<Decoder*>(h);if(!d)return -1;
    return guarded(d->error,sizeof(d->error),[&]{
        if(d->draining)return 0;
        int r=avcodec_send_packet(d->codec,nullptr);
        if(r==AVERROR(EAGAIN))return 1;
        if(r!=AVERROR_EOF)checked(r,"Drain decoder");
        d->draining=true;return 0;
    });
}
LA_EXPORT int la_ffmpeg_decoder_receive(void *h,void **out,uint32_t *w,uint32_t *height,int64_t *pts,uint32_t *gpu){
    auto d=static_cast<Decoder*>(h);if(!d)return -1;
    if(out)*out=nullptr;
    return guarded(d->error,sizeof(d->error),[&]{
        if(!out || !w || !height || !pts || !gpu)throw std::runtime_error("Missing frame outputs");
        auto p=std::make_unique<Picture>();if(!p->frame)throw std::bad_alloc();
        int r=avcodec_receive_frame(d->codec,p->frame);
        if(r==AVERROR(EAGAIN))return 1;
        if(r==AVERROR_EOF)return 2;
        checked(r,"Receive decoded frame");
        auto f=p->frame;
        if(f->width!=int(d->width) || f->height!=int(d->height) || f->pts<0 ||
           f->decode_error_flags || (f->flags&AV_FRAME_FLAG_CORRUPT))
            throw std::runtime_error("Corrupt frame or unexpected decoded geometry/timestamp");
        bool hardware=f->format==AV_PIX_FMT_D3D11;
        if(hardware!=d->hardware)throw std::runtime_error("Unexpected decoder hardware mode");
        if(hardware && (!f->data[0] || !f->hw_frames_ctx))throw std::runtime_error("Missing decoded GPU surface");
        *w=f->width;*height=f->height;*pts=f->pts;*gpu=hardware;
        p->counts=d->counts;if(hardware)++d->counts->gpu;else ++d->counts->cpu;
        *out=p.release();return 0;
    });
}
LA_EXPORT void la_ffmpeg_picture_free(void *p){delete static_cast<Picture*>(p);}
// Borrowed COM pointers remain valid until picture_free. AVFrame retains the pool/device.
LA_EXPORT int la_ffmpeg_picture_gpu(void *p,void **device,void **context,void **texture,uint32_t *slice){
    auto f=p?static_cast<Picture*>(p)->frame:nullptr;
    if(!f || f->format!=AV_PIX_FMT_D3D11 || !device || !context || !texture || !slice)return -1;
    auto fc=(AVHWFramesContext*)f->hw_frames_ctx->data;
    auto dc=(AVD3D11VADeviceContext*)fc->device_ctx->hwctx;
    *device=dc->device;*context=dc->device_context;*texture=f->data[0];*slice=uintptr_t(f->data[1]);return 0;
}
LA_EXPORT int la_ffmpeg_picture_gpu_colors(void *p) {
    auto f=p?static_cast<Picture*>(p)->frame:nullptr;
    if(!f || f->format!=AV_PIX_FMT_D3D11)return -1;
    bool hd=f->colorspace==AVCOL_SPC_BT709;
    if(f->colorspace!=AVCOL_SPC_UNSPECIFIED && f->colorspace!=AVCOL_SPC_BT470BG &&
       f->colorspace!=AVCOL_SPC_SMPTE170M && !hd)return -1;
    return (hd?1:0) | (f->color_range==AVCOL_RANGE_JPEG?2:0);
}
LA_EXPORT int la_ffmpeg_picture_bgra(void *p,uint8_t *dst,uint64_t bytes,uint32_t stride,char *err,uint32_t cap){
    return guarded(err,cap,[&]{
        auto pic=static_cast<Picture*>(p);if(!pic || !dst)throw std::runtime_error("Missing decoded picture");
        auto f=pic->frame;
        if(stride<uint32_t(f->width)*4 || bytes<uint64_t(stride)*f->height)throw std::runtime_error("Decoded output buffer too small");
        Picture cpu;
        if(f->format==AV_PIX_FMT_D3D11){
            if(!cpu.frame)throw std::bad_alloc();
            checked(av_hwframe_transfer_data(cpu.frame,f,0),"Read back decoded GPU frame");
            checked(av_frame_copy_props(cpu.frame,f),"Copy frame color properties");
            // Transfer storage can be aligned; expose only the visible picture.
            cpu.frame->width=f->width;cpu.frame->height=f->height;
            f=cpu.frame;++pic->counts->readbacks;
        }
        bgra(f,dst,stride);return 0;
    });
}
LA_EXPORT int la_ffmpeg_decoder_metrics(void *h,uint64_t *gpu,uint64_t *cpu,uint64_t *readbacks){
    if(!h || !gpu || !cpu || !readbacks)return -1;
    auto d=static_cast<Decoder*>(h);*gpu=d->counts->gpu;*cpu=d->counts->cpu;*readbacks=d->counts->readbacks;return 0;
}
}
