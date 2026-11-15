#include "letsassist_ffmpeg.h"
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/opt.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_d3d11va.h>
}
#include <chrono>
#include <cstdio>
#include <cstdarg>
#include <cstring>
#include <memory>
#include <mutex>
#include <stdexcept>

void la_ffmpeg_decoder_log_line(int level,const char *format,va_list args);

namespace {
constexpr unsigned MediaFoundationBackend=4;
struct Encoder {
    AVCodecContext *codec = nullptr;
    AVFrame *frame = nullptr;
    AVFrame *d3d_frame = nullptr;
    AVBufferRef *d3d_device = nullptr, *d3d_frames = nullptr;
    AVPacket *packet = nullptr;
    char error[512] = {};
    char backend_error[256] = {};
    uint32_t requested = 0, accepted = 0, limit = 0;
    int64_t last_pts = -1;
    bool draining = false;
    bool hevc = false;
    bool software = false;
    unsigned backend = 1; // 1 QSV, 2 AMF, 3 NVENC, 4 Media Foundation; software uses 0
    int low_power = -1;
    uint64_t frames=0, prepare_us=0, send_us=0, receive_us=0;
    ~Encoder() {
        av_packet_free(&packet);
        av_frame_free(&frame);
        avcodec_free_context(&codec);
        av_frame_free(&d3d_frame);
        av_buffer_unref(&d3d_frames); av_buffer_unref(&d3d_device);
    }
};
thread_local Encoder *active = nullptr;
struct Scope { Encoder *previous; Scope(Encoder *e):previous(active){active=e;}
    ~Scope(){active=previous;} };
std::once_flag logging;
void log_callback(void *, int level, const char *format, va_list args) {
    la_ffmpeg_decoder_log_line(level,format,args);
    if (!active) return;
    char line[2048];
    vsnprintf(line, sizeof(line), format, args);
    if(level<=AV_LOG_ERROR && (active->backend!=MediaFoundationBackend || !active->backend_error[0]))
        snprintf(active->backend_error,sizeof(active->backend_error),"%.255s",line);
    unsigned hardware_rate;
    if ((active->backend==2 && sscanf(line,"LetsAssist AMF applied: bitrate=%u",&hardware_rate)==1) ||
        (active->backend==3 && sscanf(line,"LetsAssist NVENC applied: bitrate=%u",&hardware_rate)==1))
        active->accepted=hardware_rate;
    if (strncmp(line,"VDENC: ",7)==0) {
        // Expose the runtime choice without changing the stable bridge ABI.
        active->low_power = strncmp(line+7,"ON",2)==0 ? 1 :
            (strncmp(line+7,"OFF",3)==0 ? 0 : -1);
    }
    char stage[32]; int readback, status, requested, present;
    unsigned limit, target, maximum, buffer, multiplier;
    unsigned maxFrame,maxI,maxP,lowDelay;
    long long frame;int xTarget,xBuffer,xMax,bframes,lookahead;
    if(active->software && sscanf(line,"LetsAssist x264 applied: frame=%lld TargetKbps=%d BufferKbits=%d MaxKbps=%d BFrames=%d Lookahead=%d",
       &frame,&xTarget,&xBuffer,&xMax,&bframes,&lookahead)==6 &&
       xTarget>0 && xTarget==xMax && bframes==0 && lookahead==0)
        active->accepted=uint32_t(xTarget)*1000;
    if(active->hevc && sscanf(line,"LetsAssist controls readback: stage=%31s status=%d MaxFrameSize=%u MaxFrameSizeI=%u MaxFrameSizeP=%u LowDelayBRC=%u BufferKB=%u TargetKbps=%u MaxKbps=%u Multiplier=%u",
       stage,&status,&maxFrame,&maxI,&maxP,&lowDelay,&buffer,&target,&maximum,&multiplier)==10 && status>=0)
        active->accepted=target*multiplier*1000;
    // The experimental DLL is pinned and ships the matching native patch.
    // Only independent GetVideoParam records count as accepted parameters.
    if (sscanf(line, "LetsAssist AVC limit: stage=%31s readback=%d status=%d requested=%d present=%d BitrateLimit=%u TargetKbps=%u MaxKbps=%u BufferKB=%u Multiplier=%u",
        stage,&readback,&status,&requested,&present,&limit,&target,&maximum,&buffer,&multiplier)==10
        && readback==1 && status>=0 && present==1) {
        active->accepted=target*multiplier*1000;
        active->limit=limit;
    }
}
void check(int result, const char *operation) {
    if (result>=0) return;
    char message[256], reason[128];
    av_strerror(result,reason,sizeof(reason));
    snprintf(message,sizeof(message),"%s: %s (%d)",operation,reason,result);
    throw std::runtime_error(message);
}
void option(AVCodecContext *c,const char *name,const char *value) {
    check(av_opt_set(c->priv_data,name,value,0),name);
}
bool valid_rate(uint32_t rate){return rate>=50000 && rate<=100000000;}
template<class F> int protect(Encoder *e,F function) noexcept {
    if(!e) return -1;
    Scope scope(e);
    try { e->error[0]=0; return function(); }
    catch(const std::exception &ex){snprintf(e->error,sizeof(e->error),"%s",ex.what());}
    catch(...){snprintf(e->error,sizeof(e->error),"Unexpected native encoder failure");}
    return -1;
}
uint64_t now_us() {
    return std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}
struct Timer {
    uint64_t &total; uint64_t started;
    explicit Timer(uint64_t &value):total(value),started(now_us()) {}
    ~Timer(){total+=now_us()-started;}
};
void validate_submission(Encoder *e,int64_t pts,uint32_t key) {
    const char *reason=nullptr;
    if(e->draining)reason="Encoder is draining";
    else if(pts<0)reason="Negative timestamp";
    else if(pts<=e->last_pts)reason="Non-increasing timestamp";
    else if(key>1)reason="Invalid keyframe flag";
    if(reason) {
        char detail[256];
        snprintf(detail,sizeof(detail),"%s: pts=%lld last_pts=%lld key=%u draining=%u frames=%llu gpu=%u",
            reason,(long long)pts,(long long)e->last_pts,key,unsigned(e->draining),
            (unsigned long long)e->frames,unsigned(e->d3d_frames!=nullptr));
        throw std::runtime_error(detail);
    }
}
int submit(Encoder *e,int64_t pts,uint32_t key) {
    e->frame->pts=pts;e->frame->pict_type=key?AV_PICTURE_TYPE_I:AV_PICTURE_TYPE_NONE;
    e->frame->flags=key?AV_FRAME_FLAG_KEY:0;
    int result;
    { Timer timer(e->send_us); result=avcodec_send_frame(e->codec,e->frame); }
    if(result==AVERROR(EAGAIN))return 1;
    check(result,"Send frame");
    e->last_pts=pts;
    ++e->frames;
    if(!e->hevc && !e->software && e->backend==1 && e->limit!=32)throw std::runtime_error("Driver changed BitrateLimit");
    if(e->backend==3 && e->accepted!=e->requested)
        throw std::runtime_error("NVENC did not apply the requested bitrate");
    if(e->software && e->accepted!=(e->requested/1000)*1000)
        throw std::runtime_error("x264 did not confirm the requested low-delay CBR parameters");
    return 0;
}
void convert(Encoder *e,const uint8_t *src,uint32_t stride) {
    // Same limited-range BT.601 transform as the existing compatibility encoder.
    // Respect both caller stride and FFmpeg plane alignment.
    for(int y=0;y<e->codec->height;y+=2) {
        auto *uv=e->frame->data[1]+(y/2)*e->frame->linesize[1];
        for(int x=0;x<e->codec->width;x+=2) {
            int r=0,g=0,b=0;
            for(int dy=0;dy<2;dy++) {
                auto *p=src+uint64_t(y+dy)*stride+x*4;
                auto *luma=e->frame->data[0]+(y+dy)*e->frame->linesize[0]+x;
                for(int dx=0;dx<2;dx++,p+=4) {
                    b+=p[0];g+=p[1];r+=p[2];
                    luma[dx]=((66*p[2]+129*p[1]+25*p[0]+128)>>8)+16;
                }
            }
            r/=4;g/=4;b/=4;
            uv[x]=((-38*r-74*g+112*b+128)>>8)+128;
            uv[x+1]=((112*r-94*g-18*b+128)>>8)+128;
        }
    }
}
}
void la_ffmpeg_initialize_logging(){std::call_once(logging,[]{av_log_set_callback(log_callback);});}
uint32_t la_ffmpeg_abi(void){return 3;}
static const char *hardware_encoder_name(unsigned backend,bool hevc) {
    switch(backend) {
        case 1: return hevc?"hevc_qsv":"h264_qsv";
        case 2: return hevc?"hevc_amf":"h264_amf";
        case 3: return hevc?"hevc_nvenc":"h264_nvenc";
        case MediaFoundationBackend: return hevc?"hevc_mf":"h264_mf";
        default: return nullptr;
    }
}
static int open_encoder(void *native_device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,
                  void **handle,char *error,uint32_t capacity,bool hevc=false,bool software=false,unsigned backend=1) {
    if(handle)*handle=nullptr;
    if(!handle || !error || !capacity) return -1;
    error[0]=0;
    try {
        if(w<16 || h<16 || w>8192 || h>8192 || uint64_t(w)*h>16777216 ||
           (w&1) || (h&1) || !fn || !fd || fn>240000 || fd>10000 ||
           uint64_t(fn)>uint64_t(fd)*240 || !valid_rate(rate))
            throw std::runtime_error("Invalid encoder configuration");
        if(avcodec_version()>>16 != LIBAVCODEC_VERSION_MAJOR ||
           avutil_version()>>16 != LIBAVUTIL_VERSION_MAJOR)
            throw std::runtime_error("Unsupported FFmpeg ABI");
        la_ffmpeg_initialize_logging();
        auto e=std::make_unique<Encoder>(); Scope scope(e.get());
        e->hevc=hevc;
        e->software=software;
        e->backend=software?0:backend;
        const char *name=software?"libx264":hardware_encoder_name(backend,hevc);
        const auto *codec=avcodec_find_encoder_by_name(name);
        if(!codec)throw std::runtime_error("Requested FFmpeg encoder unavailable");
        e->codec=avcodec_alloc_context3(codec);
        e->frame=av_frame_alloc();e->packet=av_packet_alloc();
        if(!e->codec || !e->frame || !e->packet)throw std::bad_alloc();
        auto *c=e->codec;
        c->width=w;c->height=h;c->time_base={1,1000};c->framerate={int(fn),int(fd)};
        c->gop_size=1800;c->max_b_frames=0;c->pix_fmt=AV_PIX_FMT_NV12;
        c->bit_rate=rate;c->rc_max_rate=uint64_t(rate)*5/4;
        c->rc_buffer_size=2000000;c->rc_initial_buffer_occupancy=1000000;
        c->strict_std_compliance=FF_COMPLIANCE_UNOFFICIAL;c->thread_count=1;
        c->color_range=AVCOL_RANGE_MPEG;c->colorspace=AVCOL_SPC_SMPTE170M;
        // Media Foundation, AMF and NVENC accept a D3D11 NV12 frame.
        if(native_device && !software && backend!=1) {
            e->d3d_device=av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_D3D11VA);
            if(!e->d3d_device)throw std::bad_alloc();
            auto *dc=(AVD3D11VADeviceContext*)((AVHWDeviceContext*)e->d3d_device->data)->hwctx;
            dc->device=(ID3D11Device*)native_device;dc->device->AddRef();
            check(av_hwdevice_ctx_init(e->d3d_device),"Capture D3D11 device");
            c->hw_device_ctx=av_buffer_ref(e->d3d_device);
            e->d3d_frames=av_hwframe_ctx_alloc(e->d3d_device);
            if(!c->hw_device_ctx || !e->d3d_frames)throw std::bad_alloc();
            auto *fc=(AVHWFramesContext*)e->d3d_frames->data;
            fc->format=AV_PIX_FMT_D3D11;fc->sw_format=AV_PIX_FMT_NV12;
            fc->width=backend==MediaFoundationBackend?w:(w+31)&~31;
            fc->height=backend==MediaFoundationBackend?h:(h+31)&~31;
            ((AVD3D11VAFramesContext*)fc->hwctx)->BindFlags=D3D11_BIND_RENDER_TARGET;
            check(av_hwframe_ctx_init(e->d3d_frames),"D3D11 NV12 pool");
            c->hw_frames_ctx=av_buffer_ref(e->d3d_frames);
            e->d3d_frame=av_frame_alloc();
            if(!c->hw_frames_ctx || !e->d3d_frame)throw std::bad_alloc();
            c->pix_fmt=AV_PIX_FMT_D3D11;
        }
        if(software) {
            c->rc_max_rate=rate;c->thread_count=4;c->flags|=AV_CODEC_FLAG_LOW_DELAY;
            option(c,"preset","veryfast");option(c,"tune","zerolatency");
            option(c,"profile","high");option(c,"forced-idr","1");
            option(c,"x264-params","scenecut=0:repeat-headers=1:rc-lookahead=0:sync-lookahead=0:bframes=0:sliced-threads=1");
        } else if(backend==MediaFoundationBackend) {
            c->rc_max_rate=rate;c->flags|=AV_CODEC_FLAG_LOW_DELAY;
            option(c,"hw_encoding","1");
            option(c,"scenario","display_remoting");
            option(c,"rate_control","cbr");
        } else if(backend!=1) {
            c->rc_max_rate=rate;c->flags|=AV_CODEC_FLAG_LOW_DELAY;
            option(c,"profile",hevc?"main":"high");
            option(c,"rc","cbr");
            if(backend==2){
                option(c,"usage","ultralowlatency");option(c,"quality","speed");
                option(c,"preanalysis","0");option(c,"forced_idr","1");
                option(c,hevc?"skip_frame":"frame_skipping","0");
                option(c,"preencode","0");
                if(!hevc)option(c,"bf","0");
            }else{
                option(c,"preset","p1");option(c,"tune","ull");
                option(c,"zerolatency","1");option(c,"rc-lookahead","0");
                option(c,"delay","0");option(c,"forced-idr","1");
            }
        } else {
        AVDictionary *opts=nullptr;
#ifdef _WIN32
        av_dict_set(&opts,"child_device_type","d3d11va",0);
#else
        throw std::runtime_error("QSV platform device selection not implemented");
#endif
        AVBufferRef *device=nullptr;
        int result;
        if(native_device) {
            av_dict_free(&opts);
            e->d3d_device=av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_D3D11VA);
            if(!e->d3d_device) throw std::bad_alloc();
            auto *dc=(AVD3D11VADeviceContext*)((AVHWDeviceContext*)e->d3d_device->data)->hwctx;
            dc->device=(ID3D11Device*)native_device; dc->device->AddRef();
            check(av_hwdevice_ctx_init(e->d3d_device),"Capture D3D11 device");
            result=av_hwdevice_ctx_create_derived(&device,AV_HWDEVICE_TYPE_QSV,e->d3d_device,0);
        } else {
            result=av_hwdevice_ctx_create(&device,AV_HWDEVICE_TYPE_QSV,"hw",opts,0);
            av_dict_free(&opts);
        }
        if(result<0){av_buffer_unref(&device);check(result,"QSV device");}
        c->hw_device_ctx=device;
        if(native_device) {
            e->d3d_frames=av_hwframe_ctx_alloc(e->d3d_device);
            if(!e->d3d_frames) throw std::bad_alloc();
            auto *fc=(AVHWFramesContext*)e->d3d_frames->data;
            fc->format=AV_PIX_FMT_D3D11;fc->sw_format=AV_PIX_FMT_NV12;
            unsigned alignment=hevc?31:15;
            fc->width=(w+alignment)&~alignment;fc->height=(h+alignment)&~alignment;fc->initial_pool_size=0;
            ((AVD3D11VAFramesContext*)fc->hwctx)->BindFlags=D3D11_BIND_RENDER_TARGET;
            check(av_hwframe_ctx_init(e->d3d_frames),"D3D11 NV12 pool");
            check(av_hwframe_ctx_create_derived(&c->hw_frames_ctx,AV_PIX_FMT_QSV,
                device,e->d3d_frames,AV_HWFRAME_MAP_READ|AV_HWFRAME_MAP_DIRECT),"Direct QSV frame mapping");
            c->pix_fmt=AV_PIX_FMT_QSV;
            e->d3d_frame=av_frame_alloc();
            if(!e->d3d_frame) throw std::bad_alloc();
        }
        option(c,"async_depth","1");option(c,"preset","veryfast");
        option(c,"low_power",hevc?"-1":"1");
        if(hevc){option(c,"gpb","0");option(c,"forced_idr","1");}else option(c,"bitrate_limit","0");
        option(c,"adaptive_i","0");option(c,"adaptive_b","0");
        option(c,"look_ahead_depth","0");option(c,"profile",hevc?"main":"high");
        option(c,"diagnostic_packet_bytes","8388608");
        }
        int opened=avcodec_open2(c,codec,nullptr);
        if(opened<0 && e->backend_error[0]){
            char detail[384];snprintf(detail,sizeof(detail),"%s open (%d): %s",name,opened,e->backend_error);
            throw std::runtime_error(detail);
        }
        check(opened,"Encoder open");
        if(backend!=1 && !software && c->has_b_frames)
            throw std::runtime_error("Hardware encoder enabled reordered B-frames");
        if(!software && backend==1 && ((!hevc && e->limit!=32) || !e->accepted))
            throw std::runtime_error("Driver did not confirm encoding parameters");
        e->frame->format=c->pix_fmt;e->frame->width=w;e->frame->height=h;
        if(!native_device) check(av_frame_get_buffer(e->frame,32),"Frame allocation");
        e->requested=rate;
        *handle=e.release(); return 0;
    }catch(const std::exception &ex){snprintf(error,capacity,"%s",ex.what());}
     catch(...){snprintf(error,capacity,"Unexpected native encoder open failure");}
    return -1;
}
void la_ffmpeg_close(void *handle){delete static_cast<Encoder*>(handle);}
const char *la_ffmpeg_encoder_name(void *handle){
    auto *e=static_cast<Encoder*>(handle);
    return e && e->codec && e->codec->codec ? e->codec->codec->name : "unopened";
}
uint32_t la_ffmpeg_backend_available(uint32_t backend,uint32_t codec){
    const char *name=hardware_encoder_name(backend,codec==1);
    return codec<=1 && name && avcodec_find_encoder_by_name(name)!=nullptr;
}
static unsigned vendor_backend(unsigned vendor){
    return vendor==0x8086?1:vendor==0x1002?2:vendor==0x10de?3:0;
}
static unsigned capture_backend(void *device){
    if(!device)return 0;
    IDXGIDevice *dx=nullptr;IDXGIAdapter *adapter=nullptr;DXGI_ADAPTER_DESC desc={};
    unsigned result=0;
    if(SUCCEEDED(static_cast<ID3D11Device*>(device)->QueryInterface(__uuidof(IDXGIDevice),(void**)&dx))){
        if(SUCCEEDED(dx->GetAdapter(&adapter))){
            if(SUCCEEDED(adapter->GetDesc(&desc)))result=vendor_backend(desc.VendorId);
            adapter->Release();
        }
        dx->Release();
    }
    return result;
}
int la_ffmpeg_open_hardware(uint32_t backend,uint32_t codec,void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,
                           void **handle,char *error,uint32_t capacity){
    if(handle)*handle=nullptr;
    if(!handle || !error || !capacity)return -1;
    error[0]=0;
    if(backend>MediaFoundationBackend || codec>1){snprintf(error,capacity,"Invalid backend or codec");return -1;}
    // Explicit diagnostic override must apply to both capability probing and live open.
    if(!backend){
        char setting[64]={};GetEnvironmentVariableA("LETSASSIST_VIDEO_ENCODER",setting,sizeof(setting));
        if(_stricmp(setting,"ffmpeg-qsv")==0)backend=1;
        else if(_stricmp(setting,"ffmpeg-amf")==0)backend=2;
        else if(_stricmp(setting,"ffmpeg-nvenc")==0)backend=3;
        else if(_stricmp(setting,"ffmpeg-mf")==0)backend=MediaFoundationBackend;
    }
    if(device){
        unsigned vendor=capture_backend(device);
        if(backend && backend!=MediaFoundationBackend && backend!=vendor){
            snprintf(error,capacity,"Capture GPU does not match the requested encoder; memory input required");return -1;
        }
        if(backend)return open_encoder(device,w,h,fn,fd,rate,handle,error,capacity,codec==1,false,backend);
        if(vendor && la_ffmpeg_backend_available(vendor,codec) &&
            open_encoder(device,w,h,fn,fd,rate,handle,error,capacity,codec==1,false,vendor)==0)return 0;
        return open_encoder(device,w,h,fn,fd,rate,handle,error,capacity,codec==1,false,MediaFoundationBackend);
    }
    if(backend)return open_encoder(device,w,h,fn,fd,rate,handle,error,capacity,codec==1,false,backend);
    // Memory-input fallback can use another installed GPU. Probe actual opens,
    // not just the presence of codec wrappers in libavcodec.
    char errors[512]={},detail[192]={};
    for(unsigned candidate=1;candidate<=MediaFoundationBackend;++candidate){
        if(candidate==MediaFoundationBackend && !la_ffmpeg_backend_available(candidate,codec))continue;
        if(open_encoder(nullptr,w,h,fn,fd,rate,handle,detail,sizeof(detail),codec==1,false,candidate)==0)return 0;
        size_t used=strlen(errors);
        snprintf(errors+used,sizeof(errors)-used,"%s%s: %.110s",used?"; ":"",
            candidate==1?"QSV":candidate==2?"AMF":candidate==3?"NVENC":"Media Foundation",detail);
    }
    snprintf(error,capacity,"%s",errors);return -1;
}
int la_ffmpeg_open_x264(uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,
                       void **handle,char *error,uint32_t capacity) {
    return open_encoder(nullptr,w,h,fn,fd,rate,handle,error,capacity,false,true);
}
int la_ffmpeg_open_codec(uint32_t codec,void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,
                        void **handle,char *error,uint32_t capacity) {
    if(codec>1){if(handle)*handle=nullptr;if(error && capacity)snprintf(error,capacity,"Unknown video codec");return -1;}
    return open_encoder(device,w,h,fn,fd,rate,handle,error,capacity,codec==1);
}
int la_ffmpeg_open(uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,
                   void **handle,char *error,uint32_t capacity) {
    return open_encoder(nullptr,w,h,fn,fd,rate,handle,error,capacity);
}
int la_ffmpeg_open_d3d11(void *device,uint32_t w,uint32_t h,uint32_t fn,uint32_t fd,uint32_t rate,
                         void **handle,char *error,uint32_t capacity) {
    if(!device) { if(handle)*handle=nullptr; if(error && capacity)snprintf(error,capacity,"Missing D3D11 device");return -1; }
    return open_encoder(device,w,h,fn,fd,rate,handle,error,capacity);
}
int la_ffmpeg_send_d3d11(void *handle,void *texture,int64_t pts,uint32_t key) {
    auto *e=static_cast<Encoder*>(handle);
    return protect(e,[&]{
        validate_submission(e,pts,key);
        if(!e->d3d_frames)throw std::runtime_error("GPU frame supplied to a memory-input encoder");
        if(!texture)throw std::runtime_error("GPU input texture is missing");
        auto *src=(ID3D11Texture2D*)texture;
        D3D11_TEXTURE2D_DESC desc;src->GetDesc(&desc);
        auto *dc=(AVD3D11VADeviceContext*)((AVHWDeviceContext*)e->d3d_device->data)->hwctx;
        ID3D11Device *owner=nullptr;src->GetDevice(&owner);
        bool same=owner==dc->device;if(owner)owner->Release();
        if(!same || desc.Width!=unsigned(e->codec->width) || desc.Height!=unsigned(e->codec->height) ||
           desc.Format!=DXGI_FORMAT_NV12 || desc.ArraySize!=1 || desc.MipLevels!=1 || desc.SampleDesc.Count!=1)
            throw std::runtime_error("GPU texture/device does not match the encoder");
        {
            Timer timer(e->prepare_us);
            av_frame_unref(e->frame);av_frame_unref(e->d3d_frame);
            check(av_hwframe_get_buffer(e->d3d_frames,e->d3d_frame,0),"GPU frame allocation");
            D3D11_BOX box={0,0,0,desc.Width,desc.Height,1};
            dc->lock(dc->lock_ctx);
            dc->device_context->CopySubresourceRegion((ID3D11Texture2D*)e->d3d_frame->data[0],
                (UINT)(uintptr_t)e->d3d_frame->data[1],0,0,0,src,0,&box);
            dc->device_context->Flush();
            dc->unlock(dc->lock_ctx);
            e->d3d_frame->width=e->codec->width;e->d3d_frame->height=e->codec->height;
            if(e->backend==1){
                e->frame->format=AV_PIX_FMT_QSV;
                e->frame->hw_frames_ctx=av_buffer_ref(e->codec->hw_frames_ctx);
                if(!e->frame->hw_frames_ctx)throw std::bad_alloc();
                check(av_hwframe_map(e->frame,e->d3d_frame,AV_HWFRAME_MAP_READ|AV_HWFRAME_MAP_DIRECT),"GPU NV12 to QSV map");
            }else check(av_frame_ref(e->frame,e->d3d_frame),"D3D11 encoder frame");
        }
        return submit(e,pts,key);
    });
}
int la_ffmpeg_send(void *handle,const uint8_t *bgra,uint64_t bytes,uint32_t stride,
                   int64_t pts,uint32_t key) {
    auto *e=static_cast<Encoder*>(handle);
    return protect(e,[&]{
        validate_submission(e,pts,key);
        if(e->d3d_frames || !bgra || stride<uint32_t(e->codec->width)*4 ||
           uint64_t(stride)*e->codec->height>bytes)
            throw std::runtime_error("Invalid frame, timestamp or encoder state");
        {
            Timer timer(e->prepare_us);
            check(av_frame_make_writable(e->frame),"Writable frame");
            convert(e,bgra,stride);
        }
        return submit(e,pts,key);
    });
}
int la_ffmpeg_send_nv12(void *handle,const uint8_t *nv12,uint64_t bytes,uint32_t stride,
                        int64_t pts,uint32_t key) {
    auto *e=static_cast<Encoder*>(handle);
    return protect(e,[&]{
        validate_submission(e,pts,key);
        const uint64_t height=e->codec->height;
        if(e->d3d_frames || !nv12 || stride<uint32_t(e->codec->width) ||
           uint64_t(stride)*(height+height/2)>bytes)
            throw std::runtime_error("Invalid NV12 frame, timestamp or encoder state");
        {
            Timer timer(e->prepare_us);
            check(av_frame_make_writable(e->frame),"Writable NV12 frame");
            for(int y=0;y<e->codec->height;y++)
                memcpy(e->frame->data[0]+y*e->frame->linesize[0],nv12+uint64_t(y)*stride,e->codec->width);
            const uint8_t *uv=nv12+height*stride;
            for(int y=0;y<e->codec->height/2;y++)
                memcpy(e->frame->data[1]+y*e->frame->linesize[1],uv+uint64_t(y)*stride,e->codec->width);
        }
        return submit(e,pts,key);
    });
}
int la_ffmpeg_metrics(void *handle,uint64_t *frames,uint64_t *prep,uint64_t *send,uint64_t *receive) {
    auto *e=static_cast<Encoder*>(handle);
    return protect(e,[&]{
        if(!frames || !prep || !send || !receive)throw std::runtime_error("Invalid metrics destination");
        *frames=e->frames;*prep=e->prepare_us;*send=e->send_us;*receive=e->receive_us;return 0;
    });
}
int la_ffmpeg_receive(void *handle,const uint8_t **data,uint32_t *bytes,
                      int64_t *pts,uint32_t *key) {
    auto *e=static_cast<Encoder*>(handle);
    return protect(e,[&]{
        if(!data || !bytes || !pts || !key)throw std::runtime_error("Invalid packet destination");
        *data=nullptr;*bytes=0;*pts=0;*key=0;
        av_packet_unref(e->packet);
        int result;
        { Timer timer(e->receive_us); result=avcodec_receive_packet(e->codec,e->packet); }
        if(result==AVERROR(EAGAIN))return 1;
        if(result==AVERROR_EOF)return 2;
        check(result,"Receive packet");
        if(e->packet->size<=0 || e->packet->size>16777216 || e->packet->pts<0)
            throw std::runtime_error("Invalid encoded packet");
        *data=e->packet->data;*bytes=e->packet->size;*pts=e->packet->pts;
        *key=(e->packet->flags&AV_PKT_FLAG_KEY)?1:0;return 0;
    });
}
int la_ffmpeg_bitrate(void *handle,uint32_t rate) {
    auto *e=static_cast<Encoder*>(handle);
    return protect(e,[&]{
        if(e->draining || !valid_rate(rate))throw std::runtime_error("Invalid bitrate/state");
        // FFmpeg's MF wrapper programs the target when the transform opens.
        if(e->backend==MediaFoundationBackend)return rate==e->requested?0:-2;
        e->codec->bit_rate=rate;e->codec->rc_max_rate=(e->software || e->backend!=1)?rate:uint64_t(rate)*5/4;
        e->requested=rate;return 0;
    });
}
int la_ffmpeg_drain(void *handle) {
    auto *e=static_cast<Encoder*>(handle);
    return protect(e,[&]{
        if(e->draining)return 0;
        int result=avcodec_send_frame(e->codec,nullptr);
        if(result==AVERROR(EAGAIN))return 1;
        if(result!=AVERROR_EOF)check(result,"Drain");
        e->draining=true;return 0;
    });
}
int la_ffmpeg_low_power(void *handle) {
    return handle ? static_cast<Encoder*>(handle)->low_power : -1;
}
int la_ffmpeg_state(void *handle,uint32_t *requested,uint32_t *accepted,uint32_t *limit) {
    auto *e=static_cast<Encoder*>(handle);
    return protect(e,[&]{
        if(!requested || !accepted || !limit)throw std::runtime_error("Invalid state destination");
        *requested=e->requested;*accepted=e->accepted;*limit=e->limit;return 0;
    });
}
const char *la_ffmpeg_error(void *handle){
    return handle?static_cast<Encoder*>(handle)->error:"Encoder is not open";
}
