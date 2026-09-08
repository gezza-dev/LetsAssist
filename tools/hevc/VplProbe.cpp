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
static void parameters(const char* stage, const mfxVideoParam& p) {
    const std::string s=std::string(stage)+"_";
    event(s+"target_kbps",p.mfx.TargetKbps);event(s+"max_kbps",p.mfx.MaxKbps);
    event(s+"buffer_kb",p.mfx.BufferSizeInKB);event(s+"initial_delay_kb",p.mfx.InitialDelayInKB);
    event(s+"brc_multiplier",p.mfx.BRCParamMultiplier);
    event(s+"rate_control",p.mfx.RateControlMethod);event(s+"profile",p.mfx.CodecProfile);
    event(s+"level",p.mfx.CodecLevel);event(s+"gop_size",p.mfx.GopPicSize);
    event(s+"gop_ref_dist",p.mfx.GopRefDist);event(s+"async_depth",p.AsyncDepth);
}
static void controls(const char* stage,const mfxExtCodingOption2& c){
    const std::string s=std::string(stage)+"_";
    event(s+"max_frame_bytes",c.MaxFrameSize);
    event(s+"min_qpi",c.MinQPI);event(s+"max_qpi",c.MaxQPI);
    event(s+"min_qpp",c.MinQPP);event(s+"max_qpp",c.MaxQPP);
    event(s+"min_qpb",c.MinQPB);event(s+"max_qpb",c.MaxQPB);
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
        if(argc!=9) throw std::runtime_error("usage_codec_width_height_output_bufferKB_mode_scene_controls");
        const bool hevc=std::string(argv[1])=="hevc";
        if(!hevc && std::string(argv[1])!="h264") throw std::runtime_error("invalid_codec");
        int w=std::stoi(argv[2]), h=std::stoi(argv[3]);
        if(!((w==1920&&h==1080)||(w==3840&&h==2160)))throw std::runtime_error("invalid_dimensions");
        const int bufferKB=std::stoi(argv[5]);
        if(bufferKB!=250 && bufferKB!=1000)throw std::runtime_error("invalid_buffer");
        const std::string mode=argv[6],scene=argv[7];
        if(mode!="cbr" && mode!="vbr")throw std::runtime_error("invalid_rate_control");
        if(scene!="simple" && scene!="complex" && scene!="continuous")throw std::runtime_error("invalid_scene");
        const std::string control=argv[8];
        if(control!="default" && control!="qp51" && control!="framecap")throw std::runtime_error("invalid_controls");
        const auto rateControl=mode=="vbr"?MFX_RATECONTROL_VBR:MFX_RATECONTROL_CBR;
        const int targets[]={2000,4000,1000,4000,1000};
        const int phaseCount=5;
        event("probe_version",4);event("hevc",hevc); event("width",w);event("height",h);
        event("continuous_scroll",scene=="continuous");event("explicit_qp51",control!="default");
        event("requested_rate_control",rateControl);event("complex_scene",scene=="complex");
        event("requested_buffer_kb",bufferKB);event("expected_frames",phaseCount*300);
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
        p.mfx.RateControlMethod=rateControl;p.mfx.TargetKbps=2000;p.mfx.MaxKbps=mode=="vbr"?2500:4000;
        p.mfx.BufferSizeInKB=bufferKB;p.mfx.GopRefDist=1;p.mfx.GopPicSize=1800;
        auto& f=p.mfx.FrameInfo;f.FourCC=MFX_FOURCC_NV12;f.ChromaFormat=MFX_CHROMAFORMAT_YUV420;
        f.Width=(w+15)&~15;f.Height=(h+15)&~15;f.CropW=w;f.CropH=h;
        f.FrameRateExtN=30;f.FrameRateExtD=1;f.PicStruct=MFX_PICSTRUCT_PROGRESSIVE;
        mfxExtCodingOption coding{};coding.Header.BufferId=MFX_EXTBUFF_CODING_OPTION;coding.Header.BufferSz=sizeof(coding);
        coding.NalHrdConformance=MFX_CODINGOPTION_OFF;coding.VuiNalHrdParameters=MFX_CODINGOPTION_OFF;
        mfxExtCodingOption2 coding2{};coding2.Header.BufferId=MFX_EXTBUFF_CODING_OPTION2;coding2.Header.BufferSz=sizeof(coding2);
        if(control!="default")coding2.MaxQPI=coding2.MaxQPP=coding2.MaxQPB=51;
        if(control=="framecap")coding2.MaxFrameSize=33334;
        mfxExtBuffer* initialExt[]={&coding.Header,&coding2.Header};p.ExtParam=initialExt;p.NumExtParam=2;
        parameters("initial_requested",p);
        controls("initial_requested",coding2);
        {auto queried=p;auto qc=coding;auto qc2=coding2;mfxExtBuffer* ext[]={&qc.Header,&qc2.Header};queried.ExtParam=ext;
         check(a.MFXVideoENCODE_Query(owner.session,&p,&queried),"query_initial");parameters("initial_queried",queried);controls("initial_queried",qc2);}
        check(a.MFXVideoENCODE_Init(owner.session,&p),"init");owner.initialized=true;
        check(a.MFXVideoENCODE_GetVideoParam(owner.session,&p),"get_initial");
        parameters("initial_accepted",p);
        controls("initial_accepted",coding2);
        event("hrd",coding.NalHrdConformance);event("gop_ref_dist",p.mfx.GopRefDist);
        event("gop_size",p.mfx.GopPicSize);
        event("initial_target_kbps",p.mfx.TargetKbps);event("initial_rate_control",p.mfx.RateControlMethod);
        auto validate=[&](){
            if(coding.NalHrdConformance!=MFX_CODINGOPTION_OFF || p.mfx.GopRefDist!=1 || p.mfx.GopPicSize<=phaseCount*300 || p.mfx.RateControlMethod!=rateControl || !p.mfx.TargetKbps)
                throw std::runtime_error("requested_config_not_preserved");
        };
        validate();
        // Fixed synthetic texture: repeatable scrolling detail, no desktop capture.
        std::vector<mfxU8> texture(w*h);
        if(scene!="simple")for(int y=0;y<h;++y)for(int x=0;x<w;++x){
            uint32_t cell=(x/8)*73856093u ^ (y/16)*19349663u;
            cell^=cell>>13;cell*=1274126177u;
            bool ink=(x%8<6 && y%16<12 && ((cell>>((x%8+y%16)%24))&1));
            texture[y*w+x]=ink?32:static_cast<mfxU8>(128+((x/3+y/2)%96));
        }
        for(auto& v:surfaces){v.s.Info=p.mfx.FrameInfo;auto fw=v.s.Info.Width,fh=v.s.Info.Height;v.data.resize(fw*fh*3/2,128);v.s.Data.Pitch=fw;v.s.Data.Y=v.data.data();v.s.Data.UV=v.data.data()+fw*fh;}
        std::ofstream file(argv[4],std::ios::binary);if(!file)throw std::runtime_error("output_open");
        const uint64_t magic=0x3142525043564548ULL;const uint32_t header[]={static_cast<uint32_t>(w),static_cast<uint32_t>(h),0,static_cast<uint32_t>(phaseCount*300)};
        file.write((const char*)&magic,8);file.write((const char*)header,sizeof(header));
        mfxBitstream bs{};bs.Data=bytes.data();bs.MaxLength=bytes.size();
        auto deadline=GetTickCount64()+180000;
        int phase=0;long long count=0,total=0,idrs=0,settled=0,unassigned=0;
        long long bins[20]{},binPackets[20]{},maxPacket=0;
        long long zeroBins[20]{},zeroTotal=0,zeroSettled=0,maxRetained=0;
        long long overFrameCap=0;
        unsigned long long fixtureBytes=24;
        auto consume=[&](mfxSyncPoint sync){
            if(!sync)return;
            auto s=a.MFXVideoCORE_SyncOperation(owner.session,sync,10000);
            if(s!=MFX_ERR_NONE){check(s,"sync");throw std::runtime_error("sync_incomplete");}
            if(bs.DataOffset+static_cast<unsigned long long>(bs.DataLength)>bytes.size())throw std::runtime_error("invalid_bitstream_bounds");
            fixtureBytes+=4ULL+bs.DataLength;
            if(bs.DataLength>16*1024*1024 || fixtureBytes>64*1024*1024)throw std::runtime_error("fixture_limit");
            auto retained=bs.DataLength;
            while(retained && bs.Data[bs.DataOffset+retained-1]==0)--retained;
            const auto zeros=bs.DataLength-retained;
            if(coding2.MaxFrameSize && bs.DataLength>coding2.MaxFrameSize)++overFrameCap;
            zeroTotal+=zeros;if(retained>maxRetained)maxRetained=retained;
            file.write((const char*)&bs.DataLength,4);file.write((char*)bs.Data+bs.DataOffset,bs.DataLength);if(!file)throw std::runtime_error("output_write");
            ++count;total+=bs.DataLength;if(bs.FrameType&MFX_FRAMETYPE_IDR){++idrs;event("idr_timestamp",bs.TimeStamp);}
            if(bs.TimeStamp==MFX_TIMESTAMP_UNKNOWN || bs.TimeStamp/900000!=static_cast<unsigned>(phase))++unassigned;
            else {
                const auto offset=bs.TimeStamp%900000;
                bins[offset/45000]+=bs.DataLength;++binPackets[offset/45000];
                zeroBins[offset/45000]+=zeros;
                if(offset>=180000){settled+=bs.DataLength;zeroSettled+=zeros;}
            }
            if(bs.DataLength>maxPacket)maxPacket=bs.DataLength;
            bs.DataLength=0;bs.DataOffset=0;
        };
        auto encode=[&](mfxFrameSurface1* surface){
            mfxStatus status; mfxSyncPoint sync=nullptr;
            do {if(GetTickCount64()>deadline)throw std::runtime_error("deadline");status=a.MFXVideoENCODE_EncodeFrameAsync(owner.session,nullptr,surface,&bs,&sync);if(status==MFX_WRN_DEVICE_BUSY)Sleep(1);}while(status==MFX_WRN_DEVICE_BUSY);
            if(status<0 && status!=MFX_ERR_MORE_DATA)check(status,"encode");
            consume(sync);return status;
        };
        for(phase=0;phase<phaseCount;++phase){
            event("phase_begin",phase);event("requested_target_kbps",targets[phase]);
            if(phase){
                // Fully drained at previous boundary; query reset against actual parameters.
                check(a.MFXVideoENCODE_GetVideoParam(owner.session,&p),"get_before_reset");
                parameters("before_reset",p);
                controls("before_reset",coding2);
                p.mfx.TargetKbps=targets[phase];
                if(mode=="vbr")p.mfx.MaxKbps=targets[phase]*5/4;
                parameters("reset_requested",p);
                controls("reset_requested",coding2);
                mfxExtEncoderResetOption reset{};reset.Header.BufferId=MFX_EXTBUFF_ENCODER_RESET_OPTION;reset.Header.BufferSz=sizeof(reset);reset.StartNewSequence=MFX_CODINGOPTION_OFF;
                mfxExtBuffer* ext[]={&coding.Header,&coding2.Header,&reset.Header};p.ExtParam=ext;p.NumExtParam=3;
                auto queried=p;auto queryCoding=coding;auto queryCoding2=coding2;auto queryReset=reset;
                mfxExtBuffer* queryExt[]={&queryCoding.Header,&queryCoding2.Header,&queryReset.Header};queried.ExtParam=queryExt;
                check(a.MFXVideoENCODE_Query(owner.session,&p,&queried),"query_reset");
                parameters("reset_queried",queried);
                controls("reset_queried",queryCoding2);
                event("query_start_new_sequence",queryReset.StartNewSequence);
                if(queryReset.StartNewSequence!=MFX_CODINGOPTION_OFF)throw std::runtime_error("new_sequence_required");
                auto begin=std::chrono::steady_clock::now();auto status=a.MFXVideoENCODE_Reset(owner.session,&p);
                const auto resetUs=std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-begin).count();
                check(status,"reset");event("reset_us",resetUs);
                p.ExtParam=initialExt;p.NumExtParam=2;
                check(a.MFXVideoENCODE_GetVideoParam(owner.session,&p),"get_after_reset");event("accepted_target_kbps",p.mfx.TargetKbps);
                parameters("reset_accepted",p);validate();
                controls("reset_accepted",coding2);
            }
            event("target_adjusted",p.mfx.TargetKbps!=targets[phase]);
            count=total=idrs=settled=unassigned=0;
            overFrameCap=0;
            maxPacket=zeroTotal=zeroSettled=maxRetained=0;for(int b=0;b<20;++b){bins[b]=0;binPackets[b]=0;zeroBins[b]=0;}
            auto phaseBegin=std::chrono::steady_clock::now();
            for(int i=0;i<300;++i){
                Surface* available=nullptr;for(auto& v:surfaces)if(!v.s.Data.Locked){available=&v;break;}
                if(!available)throw std::runtime_error("surface_pool_exhausted");
                auto& v=*available;for(int y=0;y<v.s.Info.Height;++y)memset(v.s.Data.Y+y*v.s.Data.Pitch,48+(y>=h/2?96:0),v.s.Data.Pitch);
                int left=(i%60)*w/90;for(int y=h/3;y<h*2/3;++y)memset(v.s.Data.Y+y*v.s.Data.Pitch+left,48+(y%16)*10,w/3);
                if(scene!="simple"){
                    int motionFrame=scene=="continuous"?phase*300+i:i%60;
                    if(scene=="complex" && i%60==0 && phase*300+i>0)event("scene_cut_frame",phase*300+i);
                    int shiftX=motionFrame*7%w,shiftY=motionFrame*11%h;
                    for(int y=0;y<h;++y){auto src=texture.data()+((y+shiftY)%h)*w;auto dst=v.s.Data.Y+y*v.s.Data.Pitch;
                        memcpy(dst,src+shiftX,w-shiftX);memcpy(dst+w-shiftX,src,shiftX);}
                }
                v.s.Data.TimeStamp=(phase*300+i)*3000ULL;v.s.Data.FrameOrder=phase*300+i;
                encode(&v.s);
            }
            auto drainBegin=GetTickCount64();while(encode(nullptr)!=MFX_ERR_MORE_DATA){}
            event("phase",phase);event("drain_ms",GetTickCount64()-drainBegin);event("packets",count);event("bytes",total);event("settled_bps",settled);event("idr_packets",idrs);event("unassigned_timestamps",unassigned);
            event("phase_elapsed_us",std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-phaseBegin).count());
            event("max_packet_bytes",maxPacket);
            event("packets_over_accepted_frame_cap",overFrameCap);
            event("trailing_zero_bytes",zeroTotal);event("retained_bytes",total-zeroTotal);
            event("settled_retained_bps",settled-zeroSettled);event("max_retained_packet_bytes",maxRetained);
            for(int b=0;b<20;++b){event("window_start_ms",b*500);event("window_bps",bins[b]*16);event("window_packets",binPackets[b]);event("window_trailing_zero_bps",zeroBins[b]*16);event("window_retained_bps",(bins[b]-zeroBins[b])*16);}
            if(count!=300 || unassigned)throw std::runtime_error("phase_accounting");
        }
        file.flush();if(!file)throw std::runtime_error("output_flush");
        event("success",1);return 0;
    }catch(const std::exception& e){std::cerr<<e.what()<<std::endl;event("success",0);return 1;}
}
