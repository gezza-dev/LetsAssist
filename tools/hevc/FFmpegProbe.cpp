// Standalone diagnostic. No desktop capture, networking or application integration.
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_qsv.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
}
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <psapi.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

using Clock=std::chrono::steady_clock;
static long long us(){return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now().time_since_epoch()).count();}
static void check(int r,const char* where){if(r<0){char s[256];av_strerror(r,s,sizeof(s));throw std::runtime_error(std::string(where)+": "+s);}}
static std::string quote(const std::string& s){std::string o="\"";for(unsigned char c:s){if(c=='"'||c=='\\')o+='\\';if(c>=32)o+=c;}return o+'"';}
static void event(const char* key,const std::string& v){std::cout<<"{\"event\":"<<quote(key)<<",\"value\":"<<quote(v)<<"}"<<std::endl;}
struct Resources {
    AVCodecContext* c=nullptr; AVFrame* f=av_frame_alloc(); AVFrame* gpu=av_frame_alloc(); AVPacket* p=av_packet_alloc();
    AVBufferRef* device=nullptr; AVBufferRef* pool=nullptr;
    ~Resources(){av_packet_free(&p);av_frame_free(&gpu);av_frame_free(&f);avcodec_free_context(&c);av_buffer_unref(&pool);av_buffer_unref(&device);}
};
static uint64_t cpuUs(){FILETIME a,b,k,u;if(!GetProcessTimes(GetCurrentProcess(),&a,&b,&k,&u))throw std::runtime_error("cpu_time");
    ULARGE_INTEGER x{},y{};x.LowPart=k.dwLowDateTime;x.HighPart=k.dwHighDateTime;y.LowPart=u.dwLowDateTime;y.HighPart=u.dwHighDateTime;return (x.QuadPart+y.QuadPart)/10;}
static uint64_t peakWorkingSet(){PROCESS_MEMORY_COUNTERS p{};p.cb=sizeof(p);if(!GetProcessMemoryInfo(GetCurrentProcess(),&p,sizeof(p)))throw std::runtime_error("process_memory");return p.PeakWorkingSetSize;}
static int avcIdr(const uint8_t* p,int size){int n=0;for(int i=0;i+4<size;++i){int at=-1;if(p[i]==0&&p[i+1]==0){if(p[i+2]==1)at=i+3;else if(p[i+2]==0&&p[i+3]==1)at=i+4;}if(at>=0&&at<size){if((p[at]&31)==5)++n;i=at;}}return n;}
static constexpr uint64_t magic=0x314741494446414cULL;
template<class T> static void write(std::ofstream& f,T v){f.write(reinterpret_cast<const char*>(&v),sizeof(v));if(!f)throw std::runtime_error("fixture_write");}
template<class T> static T read(std::ifstream& f){T v{};f.read(reinterpret_cast<char*>(&v),sizeof(v));if(!f)throw std::runtime_error("fixture_truncated");return v;}
static void option(AVCodecContext* c,const char* k,const char* v){check(av_opt_set(c->priv_data,k,v,0),k);}
static int irap(const uint8_t* p,int size){int n=0;for(int i=0;i+4<size;++i){int at=-1;if(p[i]==0&&p[i+1]==0){if(p[i+2]==1)at=i+3;else if(p[i+2]==0&&p[i+3]==1)at=i+4;}if(at>=0&&at+1<size){int type=(p[at]>>1)&63;if(type>=16&&type<=23)++n;i=at;}}return n;}

static std::vector<uint8_t> makeTexture(int w,int h){
    std::vector<uint8_t> texture(w*h);
    for(int y=0;y<h;++y)for(int x=0;x<w;++x){uint32_t cell=(x/8)*73856093u^(y/16)*19349663u;cell^=cell>>13;cell*=1274126177u;bool ink=x%8<6&&y%16<12&&((cell>>((x%8+y%16)%24))&1);texture[y*w+x]=ink?32:128+((x/3+y/2)%96);}
    return texture;
}
static void fillLuma(uint8_t* data,int stride,int w,int h,const std::vector<uint8_t>& texture,int i,int phaseFrames,const std::string& scene){
    int motion=scene=="continuous"?i:(i%phaseFrames)%60,shiftX=motion*7%w,shiftY=motion*11%h;
    for(int y=0;y<h;++y){auto* src=texture.data()+((y+shiftY)%h)*w;auto* dst=data+y*stride;memcpy(dst,src+shiftX,w-shiftX);memcpy(dst+w-shiftX,src,shiftX);}
}
static void crop(const std::string& path,const uint8_t* data,int stride,int w,int h){
    std::ofstream f(path,std::ios::binary);if(!f)throw std::runtime_error("crop_open");
    f<<"P5\n512 256\n255\n";int x=(w-512)/2,y=(h-256)/2;
    for(int row=0;row<256;++row)f.write(reinterpret_cast<const char*>(data+(y+row)*stride+x),512);
    if(!f)throw std::runtime_error("crop_write");
}
static int idr(const uint8_t* p,int size){int n=0;for(int i=0;i+4<size;++i){int at=-1;if(p[i]==0&&p[i+1]==0){if(p[i+2]==1)at=i+3;else if(p[i+2]==0&&p[i+3]==1)at=i+4;}if(at>=0&&at+1<size){int type=(p[at]>>1)&63;if(type==19||type==20)++n;i=at;}}return n;}
static bool nearKeyframe(int i,int phaseFrames){
    for(int at:{0,phaseFrames/2,phaseFrames*2+phaseFrames/2})
        for(int offset:{0,1,2,3,5,10,15,30})if(i==at+offset)return true;
    return false;
}
static void decode(const char* path,const std::string& scene="",int phaseFrames=0,int start=0,bool dense=false){
    std::ifstream file(path,std::ios::binary);if(!file)throw std::runtime_error("fixture_open");
    if(read<uint64_t>(file)!=magic)throw std::runtime_error("fixture_signature");
    int w=read<uint32_t>(file),h=read<uint32_t>(file),kind=read<uint32_t>(file),expected=read<uint32_t>(file);
    if((w!=1920&&w!=3840)||h!=w*9/16||(kind!=1&&kind!=2&&kind!=3)||expected<150||expected>1500)throw std::runtime_error("fixture_header");
    bool quality=!scene.empty();
    if(start<0||start>=expected||(quality&&((scene!="continuous"&&scene!="complex")||phaseFrames<30||phaseFrames>300||phaseFrames%30||phaseFrames*5!=expected)))throw std::runtime_error("quality_arguments");
    auto texture=quality?makeTexture(w,h):std::vector<uint8_t>();std::vector<uint8_t> reference(quality?w*h:0);
    Resources r;const AVCodec* codec=avcodec_find_decoder_by_name(kind==1?"hevc":(kind==3?"h264":"vp9"));if(!codec)throw std::runtime_error("decoder_missing");
    r.c=avcodec_alloc_context3(codec);if(!r.c||!r.f||!r.p)throw std::runtime_error("decoder_allocation");
    r.c->thread_count=1;r.c->pkt_timebase={1,30};r.c->err_recognition=AV_EF_EXPLODE;
    check(avcodec_open2(r.c,codec,nullptr),"decoder_open");
    int frames=0,bframes=0,packets=0,rawPackets=0,packetOrder=0,frameOrder=0,maxPending=0;uint64_t total=24;std::vector<bool> seen(expected,false);long long begin=us();
    auto receive=[&](){int ret;while((ret=avcodec_receive_frame(r.c,r.f))>=0){
        if(r.f->width!=w||r.f->height!=h||r.f->decode_error_flags)throw std::runtime_error("decoded_frame_invalid");
        if(r.f->pts<0||r.f->pts>=expected||seen[r.f->pts])throw std::runtime_error("decoded_pts_invalid");
        if(r.f->pts!=frames+start)++frameOrder;
        int i=static_cast<int>(r.f->pts);
        if(quality&&(i%30==0||i%phaseFrames==phaseFrames/2||(dense&&nearKeyframe(i,phaseFrames)))){
            if(r.f->format!=AV_PIX_FMT_YUV420P)throw std::runtime_error("quality_pixel_format");
            fillLuma(reference.data(),w,w,h,texture,i,phaseFrames,scene);
            uint64_t sse=0,edgeError=0,edges=0;
            for(int y=0;y<h;++y)for(int x=0;x<w;++x){int ref=reference[y*w+x],diff=int(r.f->data[0][y*r.f->linesize[0]+x])-ref;sse+=diff*diff;
                if(x&&std::abs(ref-int(reference[y*w+x-1]))>=32){edgeError+=std::abs(diff);++edges;}}
            std::cout<<"{\"event\":\"quality_sample\",\"pts\":"<<i<<",\"phase\":"<<i/phaseFrames<<",\"pixels\":"<<w*h<<",\"lumaSse\":"<<sse<<",\"lumaPsnrDb\":";
            if(sse)std::cout<<10*std::log10(65025.0*w*h/sse);else std::cout<<"null";
            std::cout<<",\"losslessLuma\":"<<(sse==0?"true":"false")<<",\"edgePixels\":"<<edges<<",\"edgeAbsoluteError\":"<<edgeError<<"}"<<std::endl;
            if(start==0&&i%phaseFrames==phaseFrames/2){std::string prefix=std::string(path)+".frame"+std::to_string(i);
                crop(prefix+".reference.pgm",reference.data(),w,w,h);crop(prefix+".decoded.pgm",r.f->data[0],r.f->linesize[0],w,h);}
        }
        seen[r.f->pts]=true;++frames;if(r.f->pict_type==AV_PICTURE_TYPE_B)++bframes;av_frame_unref(r.f);
    }if(ret!=AVERROR(EAGAIN)&&ret!=AVERROR_EOF)check(ret,"decode_receive");return ret;};
    while(file.peek()!=EOF){
        int64_t pts=read<int64_t>(file);uint32_t size=read<uint32_t>(file);total+=12ULL+size;
        if(!size||size>16*1024*1024||total>128*1024*1024||++rawPackets>expected)throw std::runtime_error("fixture_limit");
        check(av_new_packet(r.p,size),"packet_alloc");file.read(reinterpret_cast<char*>(r.p->data),size);if(!file)throw std::runtime_error("fixture_truncated");
        if(rawPackets<=start){av_packet_unref(r.p);continue;}
        ++packets;if(pts!=packets-1+start)++packetOrder;
        r.p->pts=r.p->dts=pts;check(avcodec_send_packet(r.c,r.p),"decode_send");av_packet_unref(r.p);receive();
        maxPending=std::max(maxPending,packets-frames);
    }
    check(avcodec_send_packet(r.c,nullptr),"decode_drain");if(receive()!=AVERROR_EOF)throw std::runtime_error("decoder_not_drained");
    bool complete=frames==expected-start&&packets==expected-start&&rawPackets==expected;
    std::cout<<"{\"event\":\"decode_summary\",\"frames\":"<<frames<<",\"packets\":"<<packets<<",\"bFrames\":"<<bframes
        <<",\"zeroBRequirementMet\":"<<(bframes==0?"true":"false")<<",\"packetOrderViolations\":"<<packetOrder
        <<",\"frameOrderViolations\":"<<frameOrder<<",\"maxPendingPacketsAfterReceive\":"<<maxPending
        <<",\"startFrame\":"<<start<<",\"decoderThreads\":1,\"elapsedUs\":"<<us()-begin<<",\"success\":"<<(complete?"true":"false")<<"}"<<std::endl;
    if(!complete)throw std::runtime_error("decode_frame_count");
}

static void encode(int argc,char** argv){
    if(argc!=10&&argc!=13&&argc!=14&&argc!=15&&argc!=16&&argc!=17)throw std::runtime_error("usage: encode mode width scene output phaseFrames adapter rates runtimeBufferKB [initialBufferKB lowPower preset [diagnosticPacketBytes [keyframes [burstControl [bitrateLimit]]]]]");
    std::string mode=argv[2],scene=argv[4];int w=std::stoi(argv[3]),h=w*9/16,phaseFrames=std::stoi(argv[6]),adapter=std::stoi(argv[7]);
    if((mode!="qsv-cpu"&&mode!="qsv-upload"&&mode!="vp9"&&mode!="h264-qsv"&&mode!="x264"&&mode!="x264-cbr")||(w!=1920&&w!=3840)||(scene!="continuous"&&scene!="complex")||phaseFrames<30||phaseFrames>300||phaseFrames%30||adapter<0||adapter>15)throw std::runtime_error("invalid_arguments");
    std::string rates=argv[8];if(rates!="dynamic"&&rates!="fixed")throw std::runtime_error("invalid_rate_test");
    int bufferKB=std::stoi(argv[9]);if(bufferKB!=250&&bufferKB!=1000)throw std::runtime_error("invalid_buffer");
    int initialBufferKB=argc>=13?std::stoi(argv[10]):bufferKB;
    std::string lowPower=argc>=13?argv[11]:"auto",preset=argc>=13?argv[12]:"medium";
    int diagnosticPacketBytes=argc>=14?std::stoi(argv[13]):0;
    std::string keyframes=argc>=15?argv[14]:"none";if(keyframes!="none"&&keyframes!="request")throw std::runtime_error("invalid_keyframes");
    std::string control=argc>=16?argv[15]:"baseline";
    std::string bitrateLimit=argc==17?argv[16]:"auto";
    if(bitrateLimit!="auto"&&bitrateLimit!="0"&&bitrateLimit!="1")throw std::runtime_error("invalid_bitrate_limit");
    if(bitrateLimit!="auto"&&mode!="h264-qsv")throw std::runtime_error("bitrate_limit_requires_h264_qsv");
    std::cout<<"{\"event\":\"bitrate_limit_request\",\"value\":"<<quote(bitrateLimit)<<"}"<<std::endl;
    if(control!="baseline"&&control!="icap125"&&control!="icap250"&&control!="lowdelay"&&control!="icap125-lowdelay"&&control!="allcap125"&&control!="allcap125-lowdelay")throw std::runtime_error("invalid_burst_control");
    if((mode=="vp9"||(mode=="x264"||mode=="x264-cbr")||mode=="h264-qsv")&&control!="baseline")throw std::runtime_error("burst_control_requires_qsv");
    int maxI=(control=="icap125"||control=="icap125-lowdelay")?125000:(control=="icap250"?250000:0);
    int maxAll=(control=="allcap125"||control=="allcap125-lowdelay")?125000:0;bool lowDelay=control=="lowdelay"||control=="icap125-lowdelay"||control=="allcap125-lowdelay";
    std::cout<<"{\"event\":\"burst_request\",\"profile\":"<<quote(control)<<",\"maxFrameSize\":"<<maxAll<<",\"maxFrameSizeI\":"<<maxI<<",\"lowDelayBrc\":"<<(lowDelay?16:0)<<"}"<<std::endl;
    if(diagnosticPacketBytes!=0&&diagnosticPacketBytes!=2097152&&diagnosticPacketBytes!=8388608)throw std::runtime_error("invalid_diagnostic_allocation");
    if((initialBufferKB!=250&&initialBufferKB!=1000)||(lowPower!="auto"&&lowPower!="0"&&lowPower!="1")||(preset!="medium"&&preset!="veryfast"))throw std::runtime_error("invalid_profile");
    std::cout<<"{\"event\":\"profile_request\",\"initialBufferKB\":"<<initialBufferKB<<",\"runtimeBufferKB\":"<<bufferKB
        <<",\"lowPower\":"<<quote(lowPower)<<",\"preset\":"<<quote(preset)<<",\"diagnosticPacketBytes\":"<<diagnosticPacketBytes<<",\"gpb\":0}"<<std::endl;
    bool qsv=mode=="qsv-cpu"||mode=="qsv-upload"||mode=="h264-qsv",upload=mode=="qsv-upload",avc=mode=="h264-qsv"||(mode=="x264"||mode=="x264-cbr");int expected=phaseFrames*5;
    Resources r;const AVCodec* codec=avcodec_find_encoder_by_name(avc?(qsv?"h264_qsv":"libx264"):(qsv?"hevc_qsv":"libvpx-vp9"));if(!codec)throw std::runtime_error("encoder_missing");
    r.c=avcodec_alloc_context3(codec);if(!r.c||!r.f||!r.gpu||!r.p)throw std::runtime_error("allocation");
    r.c->width=w;r.c->height=h;r.c->time_base={1,30};r.c->framerate={30,1};r.c->gop_size=1800;r.c->max_b_frames=0;
    r.c->bit_rate=2000000;r.c->rc_max_rate=mode=="x264-cbr"?2000000:2500000;r.c->rc_buffer_size=initialBufferKB*8000;r.c->rc_initial_buffer_occupancy=initialBufferKB*4000;
    r.c->strict_std_compliance=FF_COMPLIANCE_UNOFFICIAL;r.c->thread_count=4;
    r.c->pix_fmt=qsv?(upload?AV_PIX_FMT_QSV:AV_PIX_FMT_NV12):AV_PIX_FMT_YUV420P;
    if(qsv){
        if(maxI)option(r.c,"max_frame_size_i",std::to_string(maxI).c_str());
        if(maxAll)option(r.c,"max_frame_size",std::to_string(maxAll).c_str());
        if(lowDelay)option(r.c,"low_delay_brc","1");
        if(diagnosticPacketBytes)option(r.c,"diagnostic_packet_bytes",std::to_string(diagnosticPacketBytes).c_str());
        AVDictionary* opts=nullptr;av_dict_set(&opts,"child_device_type","d3d11va",0);av_dict_set(&opts,"child_device",std::to_string(adapter).c_str(),0);
        int ret=av_hwdevice_ctx_create(&r.device,AV_HWDEVICE_TYPE_QSV,"hw",opts,0);av_dict_free(&opts);check(ret,"qsv_d3d11_device");
        r.c->hw_device_ctx=av_buffer_ref(r.device);
        if(upload){r.pool=av_hwframe_ctx_alloc(r.device);if(!r.pool)throw std::runtime_error("pool_alloc");
            auto* pool=reinterpret_cast<AVHWFramesContext*>(r.pool->data);pool->format=AV_PIX_FMT_QSV;pool->sw_format=AV_PIX_FMT_NV12;
            pool->width=(w+31)&~31;pool->height=(h+31)&~31;pool->initial_pool_size=8;
            reinterpret_cast<AVQSVFramesContext*>(pool->hwctx)->frame_type=MFX_MEMTYPE_VIDEO_MEMORY_ENCODER_TARGET;
            check(av_hwframe_ctx_init(r.pool),"qsv_pool_init");r.c->hw_frames_ctx=av_buffer_ref(r.pool);
        }
        option(r.c,"async_depth","1");option(r.c,"preset",preset.c_str());if(lowPower!="auto")option(r.c,"low_power",lowPower.c_str());
        if(bitrateLimit!="auto")option(r.c,"bitrate_limit",bitrateLimit.c_str());
        if(!avc)option(r.c,"gpb","0");option(r.c,"adaptive_i","0");option(r.c,"adaptive_b","0");option(r.c,"look_ahead_depth","0");option(r.c,"profile",avc?"high":"main");
    }else if((mode=="x264"||mode=="x264-cbr")){option(r.c,"preset",preset.c_str());option(r.c,"tune","zerolatency");option(r.c,"forced-idr","1");option(r.c,"x264-params","scenecut=0:repeat-headers=1");}else{option(r.c,"deadline","realtime");option(r.c,"cpu-used","8");option(r.c,"lag-in-frames","0");option(r.c,"row-mt","1");option(r.c,"drop-threshold","0");}
    event("mode",mode);event("scene",scene);event("rate_test",rates);event("ffmpeg_version",av_version_info());event("avcodec_configuration",avcodec_configuration());
    long long openBegin=us();check(avcodec_open2(r.c,codec,nullptr),"encoder_open");
    std::cout<<"{\"event\":\"open\",\"elapsedUs\":"<<us()-openBegin<<",\"width\":"<<w<<",\"height\":"<<h<<",\"expectedFrames\":"<<expected<<",\"adapterIndex\":"<<adapter<<"}"<<std::endl;
    // FFmpeg's pinned QSV wrapper sizes packets at open. Runtime BRC changes do
    // not resize that allocation. This isolates an initial large allocation
    // from the subsequent BRC request, without accessing private FFmpeg fields.
    r.c->rc_buffer_size=bufferKB*8000;r.c->rc_initial_buffer_occupancy=bufferKB*4000;
    r.f->format=qsv?AV_PIX_FMT_NV12:AV_PIX_FMT_YUV420P;r.f->width=w;r.f->height=h;check(av_frame_get_buffer(r.f,32),"frame_buffer");
    auto texture=makeTexture(w,h);
    std::ofstream file(argv[5],std::ios::binary);if(!file)throw std::runtime_error("fixture_open");write(file,magic);write(file,uint32_t(w));write(file,uint32_t(h));write(file,uint32_t(avc?3:(qsv?1:2)));write(file,uint32_t(expected));
    std::vector<long long> submitted(expected),bins((expected+14)/15),zeroBins(bins.size()),phaseBytes(5),phaseZeros(5),phaseMax(5),phaseIrap(5),phaseKeys(5),phaseCount(5),settled(5),latencies,uploads;
    std::vector<bool> seen(expected,false);long long begin=us(),bytes=0;uint64_t cpuBegin=cpuUs();int packets=0,latestInput=-1,maxEncodeLag=0,packetOrder=0;uint64_t fixtureBytes=24;
    auto receive=[&](){int ret;while((ret=avcodec_receive_packet(r.c,r.p))>=0){
        int64_t pts=r.p->pts;if(pts<0||pts>=expected||seen[pts]||!submitted[pts]||r.p->size<=0)throw std::runtime_error("packet_accounting");
        if(pts!=packets)++packetOrder;maxEncodeLag=std::max(maxEncodeLag,latestInput-static_cast<int>(pts));
        seen[pts]=true;int ph=pts/phaseFrames,bin=pts/15;long long latency=us()-submitted[pts];latencies.push_back(latency);
        int zeros=0;while(zeros<r.p->size&&r.p->data[r.p->size-1-zeros]==0)++zeros;
        int randomAccess=avc?avcIdr(r.p->data,r.p->size):(qsv?irap(r.p->data,r.p->size):0);
        bytes+=r.p->size;bins[bin]+=r.p->size;zeroBins[bin]+=zeros;phaseBytes[ph]+=r.p->size;phaseZeros[ph]+=zeros;phaseMax[ph]=std::max(phaseMax[ph],(long long)r.p->size);phaseIrap[ph]+=randomAccess;phaseKeys[ph]+=!!(r.p->flags&AV_PKT_FLAG_KEY);++phaseCount[ph];
        if(pts%phaseFrames>=phaseFrames/2)settled[ph]+=r.p->size;
        fixtureBytes+=12ULL+r.p->size;if(r.p->size>16*1024*1024||fixtureBytes>128*1024*1024)throw std::runtime_error("fixture_limit");
        write(file,pts);write(file,uint32_t(r.p->size));file.write(reinterpret_cast<const char*>(r.p->data),r.p->size);if(!file)throw std::runtime_error("fixture_write");
        std::cout<<"{\"event\":\"packet\",\"pts\":"<<pts<<",\"bytes\":"<<r.p->size<<",\"trailingZeros\":"<<zeros<<",\"key\":"<<!!(r.p->flags&AV_PKT_FLAG_KEY)<<",\"irapNals\":"<<randomAccess<<",\"idrNals\":"<<(avc?avcIdr(r.p->data,r.p->size):(qsv?idr(r.p->data,r.p->size):0))<<",\"submitToPacketUs\":"<<latency<<"}"<<std::endl;
        ++packets;av_packet_unref(r.p);
    }if(ret!=AVERROR(EAGAIN)&&ret!=AVERROR_EOF)check(ret,"encode_receive");return ret;};
    int targets[]={2000000,4000000,1000000,4000000,1000000};
    if(rates=="fixed")for(int& target:targets)target=2000000;
    for(int i=0;i<expected;++i){
        if(us()-begin>270000000)throw std::runtime_error("encode_deadline");
        if(i%phaseFrames==0){int ph=i/phaseFrames;r.c->bit_rate=targets[ph];r.c->rc_max_rate=mode=="x264-cbr"?targets[ph]:targets[ph]*5/4;
            std::cout<<"{\"event\":\"rate_request\",\"frame\":"<<i<<",\"targetBps\":"<<r.c->bit_rate<<",\"maxBps\":"<<r.c->rc_max_rate<<",\"bufferBits\":"<<r.c->rc_buffer_size<<",\"driverAcceptanceVerified\":false}"<<std::endl;}
        check(av_frame_make_writable(r.f),"frame_writable");
        fillLuma(r.f->data[0],r.f->linesize[0],w,h,texture,i,phaseFrames,scene);
        for(int p=1;p<(qsv?2:3);++p)for(int y=0;y<h/2;++y)memset(r.f->data[p]+y*r.f->linesize[p],128,qsv?w:w/2);
        r.f->pts=i;AVFrame* input=r.f;
        if(upload){av_frame_unref(r.gpu);long long t=us();check(av_hwframe_get_buffer(r.pool,r.gpu,0),"gpu_frame");r.gpu->width=w;r.gpu->height=h;check(av_hwframe_transfer_data(r.gpu,r.f,0),"gpu_upload");r.gpu->pts=i;uploads.push_back(us()-t);input=r.gpu;}
        bool request=keyframes=="request"&&(i==phaseFrames/2||i==phaseFrames*2+phaseFrames/2);
        input->pict_type=request?AV_PICTURE_TYPE_I:AV_PICTURE_TYPE_NONE;input->flags=request?AV_FRAME_FLAG_KEY:0;
        if(request)std::cout<<"{\"event\":\"keyframe_request\",\"frame\":"<<i<<"}"<<std::endl;
        submitted[i]=us();latestInput=i;int ret=avcodec_send_frame(r.c,input);if(ret==AVERROR(EAGAIN)){receive();ret=avcodec_send_frame(r.c,input);}
        if(ret<0)event("failed_input_frame",std::to_string(i));check(ret,"encode_send");receive();
    }
    check(avcodec_send_frame(r.c,nullptr),"encode_drain");if(receive()!=AVERROR_EOF)throw std::runtime_error("encoder_not_drained");
    if(packets!=expected)throw std::runtime_error("packet_count");
    for(int ph=0;ph<5;++ph)std::cout<<"{\"event\":\"phase\",\"phase\":"<<ph<<",\"packets\":"<<phaseCount[ph]<<",\"bytes\":"<<phaseBytes[ph]<<",\"settledBps\":"<<settled[ph]*8*30/(phaseFrames-phaseFrames/2)<<",\"trailingZeros\":"<<phaseZeros[ph]<<",\"maxPacketBytes\":"<<phaseMax[ph]<<",\"irapNals\":"<<phaseIrap[ph]<<",\"keyPackets\":"<<phaseKeys[ph]<<"}"<<std::endl;
    for(size_t b=0;b<bins.size();++b)std::cout<<"{\"event\":\"window\",\"startMs\":"<<b*500<<",\"bps\":"<<bins[b]*16<<",\"trailingZeroBps\":"<<zeroBins[b]*16<<"}"<<std::endl;
    std::sort(latencies.begin(),latencies.end());std::sort(uploads.begin(),uploads.end());
    std::cout<<"{\"event\":\"encode_order\",\"packetOrderViolations\":"<<packetOrder<<",\"maxInputFrameLead\":"<<maxEncodeLag<<"}"<<std::endl;
    std::cout<<"{\"event\":\"encode_summary\",\"packets\":"<<packets<<",\"bytes\":"<<bytes<<",\"elapsedUs\":"<<us()-begin<<",\"submitToPacketP50Us\":"<<latencies[latencies.size()/2]<<",\"submitToPacketP95Us\":"<<latencies[latencies.size()*95/100]<<",\"uploadP95Us\":"<<(uploads.empty()?0:uploads[uploads.size()*95/100])<<",\"cpuTimeUs\":"<<cpuUs()-cpuBegin<<",\"peakWorkingSetBytes\":"<<peakWorkingSet()<<",\"success\":true}"<<std::endl;
}
int main(int argc,char** argv){try{av_log_set_level(AV_LOG_DEBUG);if((argc==5||argc==6)&&(std::string(argv[1])=="quality"||std::string(argv[1])=="quality-v4"))decode(argv[2],argv[3],std::stoi(argv[4]),argc==6?std::stoi(argv[5]):0,std::string(argv[1])=="quality-v4");else if(argc==3&&std::string(argv[1])=="decode")decode(argv[2]);else if(argc>1&&std::string(argv[1])=="encode")encode(argc,argv);else if(argc==2&&std::string(argv[1])=="inventory"){
    event("ffmpeg_version",av_version_info());event("configuration",avcodec_configuration());event("license",avcodec_license());
    for(auto name:{"libx264","hevc_qsv","h264_qsv","hevc_nvenc","hevc_amf","hevc_vaapi","hevc_videotoolbox","libvpx-vp9"})std::cout<<"{\"event\":\"compiled_encoder\",\"name\":"<<quote(name)<<",\"present\":"<<(avcodec_find_encoder_by_name(name)?"true":"false")<<"}"<<std::endl;
    AVHWDeviceType type=AV_HWDEVICE_TYPE_NONE;while((type=av_hwdevice_iterate_types(type))!=AV_HWDEVICE_TYPE_NONE)event("compiled_hwdevice",av_hwdevice_get_type_name(type));
}else throw std::runtime_error("invalid_command");return 0;}catch(const std::exception& e){event("error",e.what());return 1;}}
