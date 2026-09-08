#include <windows.h>
#include <vpl/mfxdispatcher.h>
#include <vpl/mfxvideo.h>
#include <iostream>
#include <fstream>
#include <vector>
#include <string>
#include <stdexcept>
#include <chrono>

// JSON-lines checkpoints survive a driver hang and the parent's watchdog.
static void event(const std::string& name, long long value) {
    std::cout << "{\"event\":\"" << name << "\",\"value\":" << value << "}" << std::endl;
}
static void check(mfxStatus s, const char* step) {
    event(step,s); if(s<0) throw std::runtime_error(step);
}
struct Api {
    HMODULE dll = LoadLibraryExW(L"libvpl.dll",nullptr,LOAD_LIBRARY_SEARCH_SYSTEM32);
#define FN(n) decltype(&n) n = nullptr;
    FN(MFXLoad) FN(MFXUnload) FN(MFXCreateConfig) FN(MFXSetConfigFilterProperty)
    FN(MFXCreateSession) FN(MFXClose) FN(MFXQueryVersion)
    FN(MFXVideoENCODE_Init) FN(MFXVideoENCODE_GetVideoParam) FN(MFXVideoENCODE_Query)
    FN(MFXVideoENCODE_Reset) FN(MFXVideoENCODE_EncodeFrameAsync)
    FN(MFXVideoCORE_SyncOperation) FN(MFXVideoENCODE_Close)
#undef FN
    Api() {
        if(!dll) throw std::runtime_error("system_libvpl_missing");
#define LOAD(n) n=reinterpret_cast<decltype(n)>(GetProcAddress(dll,#n)); if(!n) throw std::runtime_error(#n);
        LOAD(MFXLoad) LOAD(MFXUnload) LOAD(MFXCreateConfig) LOAD(MFXSetConfigFilterProperty)
        LOAD(MFXCreateSession) LOAD(MFXClose) LOAD(MFXQueryVersion)
        LOAD(MFXVideoENCODE_Init) LOAD(MFXVideoENCODE_GetVideoParam) LOAD(MFXVideoENCODE_Query)
        LOAD(MFXVideoENCODE_Reset) LOAD(MFXVideoENCODE_EncodeFrameAsync)
        LOAD(MFXVideoCORE_SyncOperation) LOAD(MFXVideoENCODE_Close)
#undef LOAD
    }
    ~Api(){if(dll) FreeLibrary(dll);}
};
struct Session {
    Api& a; mfxLoader loader=nullptr; mfxSession session=nullptr; bool initialized=false;
    ~Session(){if(session){if(initialized)a.MFXVideoENCODE_Close(session);a.MFXClose(session);}if(loader)a.MFXUnload(loader);}
};
int main(int argc,char** argv) {
    try {
        // Storage outlives the session even on an error with pending GPU work.
        struct Surface {mfxFrameSurface1 s{};std::vector<mfxU8> data;};
        std::vector<Surface> surfaces(8);
        std::vector<mfxU8> bytes(32*1024*1024);
        if(argc!=5) throw std::runtime_error("usage_codec_width_height_output");
        const bool hevc=std::string(argv[1])=="hevc";
        if(!hevc && std::string(argv[1])!="h264") throw std::runtime_error("invalid_codec");
        int w=std::stoi(argv[2]), h=std::stoi(argv[3]);
        if(!((w==1920&&h==1080)||(w==3840&&h==2160)))throw std::runtime_error("invalid_dimensions");
        event("probe_version",1);event("hevc",hevc); event("width",w);event("height",h);
        Api a; Session owner{a}; owner.loader=a.MFXLoad();
        if(!owner.loader)throw std::runtime_error("loader_failed");
        auto filter=[&](const char* key,mfxU32 v){auto c=a.MFXCreateConfig(owner.loader);if(!c)throw std::runtime_error("config_failed");mfxVariant value{};value.Type=MFX_VARIANT_TYPE_U32;value.Data.U32=v;check(a.MFXSetConfigFilterProperty(c,(mfxU8*)key,value),"filter");};
        filter("mfxImplDescription.Impl",MFX_IMPL_TYPE_HARDWARE);
        filter("mfxImplDescription.VendorID",0x8086);
        filter("mfxImplDescription.mfxEncoderDescription.encoder.CodecID",hevc?MFX_CODEC_HEVC:MFX_CODEC_AVC);
        check(a.MFXCreateSession(owner.loader,0,&owner.session),"create_session");
        mfxVersion version{};check(a.MFXQueryVersion(owner.session,&version),"query_version");event("api_major",version.Major);event("api_minor",version.Minor);
        mfxVideoParam p{};p.AsyncDepth=1;p.IOPattern=MFX_IOPATTERN_IN_SYSTEM_MEMORY;
        p.mfx.CodecId=hevc?MFX_CODEC_HEVC:MFX_CODEC_AVC;p.mfx.TargetUsage=MFX_TARGETUSAGE_BALANCED;
        p.mfx.RateControlMethod=MFX_RATECONTROL_CBR;p.mfx.TargetKbps=2000;p.mfx.MaxKbps=4000;
        p.mfx.BufferSizeInKB=1000;p.mfx.GopRefDist=1;p.mfx.GopPicSize=1800;
        auto& f=p.mfx.FrameInfo;f.FourCC=MFX_FOURCC_NV12;f.ChromaFormat=MFX_CHROMAFORMAT_YUV420;
        f.Width=(w+15)&~15;f.Height=(h+15)&~15;f.CropW=w;f.CropH=h;
        f.FrameRateExtN=30;f.FrameRateExtD=1;f.PicStruct=MFX_PICSTRUCT_PROGRESSIVE;
        mfxExtCodingOption coding{};coding.Header.BufferId=MFX_EXTBUFF_CODING_OPTION;coding.Header.BufferSz=sizeof(coding);
        coding.NalHrdConformance=MFX_CODINGOPTION_OFF;coding.VuiNalHrdParameters=MFX_CODINGOPTION_OFF;
        mfxExtBuffer* initialExt[]={&coding.Header};p.ExtParam=initialExt;p.NumExtParam=1;
        check(a.MFXVideoENCODE_Init(owner.session,&p),"init");owner.initialized=true;
        check(a.MFXVideoENCODE_GetVideoParam(owner.session,&p),"get_initial");
        event("hrd",coding.NalHrdConformance);event("gop_ref_dist",p.mfx.GopRefDist);
        event("gop_size",p.mfx.GopPicSize);
        event("initial_target_kbps",p.mfx.TargetKbps);event("initial_rate_control",p.mfx.RateControlMethod);
        if(coding.NalHrdConformance!=MFX_CODINGOPTION_OFF || p.mfx.GopRefDist!=1 || p.mfx.GopPicSize<=900)throw std::runtime_error("requested_config_not_preserved");
        for(auto& v:surfaces){v.s.Info=p.mfx.FrameInfo;auto fw=v.s.Info.Width,fh=v.s.Info.Height;v.data.resize(fw*fh*3/2,128);v.s.Data.Pitch=fw;v.s.Data.Y=v.data.data();v.s.Data.UV=v.data.data()+fw*fh;}
        std::ofstream file(argv[4],std::ios::binary);if(!file)throw std::runtime_error("output_open");
        const uint64_t magic=0x3142525043564548ULL;const uint32_t header[]={static_cast<uint32_t>(w),static_cast<uint32_t>(h),0,900};
        file.write((const char*)&magic,8);file.write((const char*)header,sizeof(header));
        mfxBitstream bs{};bs.Data=bytes.data();bs.MaxLength=bytes.size();
        auto deadline=GetTickCount64()+180000;
        int phase=0;long long count=0,total=0,idrs=0,settled=0,unassigned=0;
        auto consume=[&](mfxSyncPoint sync){
            if(!sync)return;
            auto s=a.MFXVideoCORE_SyncOperation(owner.session,sync,10000);
            if(s!=MFX_ERR_NONE){check(s,"sync");throw std::runtime_error("sync_incomplete");}
            if(bs.DataOffset+static_cast<unsigned long long>(bs.DataLength)>bytes.size())throw std::runtime_error("invalid_bitstream_bounds");
            file.write((const char*)&bs.DataLength,4);file.write((char*)bs.Data+bs.DataOffset,bs.DataLength);if(!file)throw std::runtime_error("output_write");
            ++count;total+=bs.DataLength;if(bs.FrameType&MFX_FRAMETYPE_IDR){++idrs;event("idr_timestamp",bs.TimeStamp);}
            if(bs.TimeStamp==MFX_TIMESTAMP_UNKNOWN || bs.TimeStamp/900000!=static_cast<unsigned>(phase))++unassigned;
            else if(bs.TimeStamp%900000>=180000)settled+=bs.DataLength;
            bs.DataLength=0;bs.DataOffset=0;
        };
        auto encode=[&](mfxFrameSurface1* surface){
            mfxStatus status; mfxSyncPoint sync=nullptr;
            do {if(GetTickCount64()>deadline)throw std::runtime_error("deadline");status=a.MFXVideoENCODE_EncodeFrameAsync(owner.session,nullptr,surface,&bs,&sync);if(status==MFX_WRN_DEVICE_BUSY)Sleep(1);}while(status==MFX_WRN_DEVICE_BUSY);
            if(status<0 && status!=MFX_ERR_MORE_DATA)check(status,"encode");
            consume(sync);return status;
        };
        for(phase=0;phase<3;++phase){
            if(phase){
                // Fully drained at previous boundary; query reset against actual parameters.
                check(a.MFXVideoENCODE_GetVideoParam(owner.session,&p),"get_before_reset");
                p.mfx.TargetKbps=phase==1?4000:1000;
                mfxExtEncoderResetOption reset{};reset.Header.BufferId=MFX_EXTBUFF_ENCODER_RESET_OPTION;reset.Header.BufferSz=sizeof(reset);reset.StartNewSequence=MFX_CODINGOPTION_OFF;
                mfxExtBuffer* ext[]={&coding.Header,&reset.Header};p.ExtParam=ext;p.NumExtParam=2;
                auto queried=p;check(a.MFXVideoENCODE_Query(owner.session,&p,&queried),"query_reset");
                event("query_start_new_sequence",reset.StartNewSequence);
                if(reset.StartNewSequence!=MFX_CODINGOPTION_OFF)throw std::runtime_error("new_sequence_required");
                auto begin=GetTickCount64();auto status=a.MFXVideoENCODE_Reset(owner.session,&p);check(status,"reset");event("reset_ms",GetTickCount64()-begin);
                p.ExtParam=initialExt;p.NumExtParam=1;
                check(a.MFXVideoENCODE_GetVideoParam(owner.session,&p),"get_after_reset");event("accepted_target_kbps",p.mfx.TargetKbps);
                if(p.mfx.TargetKbps!=(phase==1?4000:1000))throw std::runtime_error("target_not_preserved");
            }
            count=total=idrs=settled=unassigned=0;
            for(int i=0;i<300;++i){
                Surface* available=nullptr;for(auto& v:surfaces)if(!v.s.Data.Locked){available=&v;break;}
                if(!available)throw std::runtime_error("surface_pool_exhausted");
                auto& v=*available;for(int y=0;y<v.s.Info.Height;++y)memset(v.s.Data.Y+y*v.s.Data.Pitch,48+(y>=h/2?96:0),v.s.Data.Pitch);
                int left=(i%60)*w/90;for(int y=h/3;y<h*2/3;++y)memset(v.s.Data.Y+y*v.s.Data.Pitch+left,48+(y%16)*10,w/3);
                v.s.Data.TimeStamp=(phase*300+i)*3000ULL;v.s.Data.FrameOrder=phase*300+i;
                encode(&v.s);
            }
            auto drainBegin=GetTickCount64();while(encode(nullptr)!=MFX_ERR_MORE_DATA){}
            event("phase",phase);event("drain_ms",GetTickCount64()-drainBegin);event("packets",count);event("bytes",total);event("settled_bps",settled);event("idr_packets",idrs);event("unassigned_timestamps",unassigned);
            if(count!=300 || unassigned)throw std::runtime_error("phase_accounting");
        }
        file.flush();if(!file)throw std::runtime_error("output_flush");
        event("success",1);return 0;
    }catch(const std::exception& e){std::cerr<<e.what()<<std::endl;event("success",0);return 1;}
}
