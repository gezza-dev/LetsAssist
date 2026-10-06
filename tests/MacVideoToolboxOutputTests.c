/* Callback output regression, synthetic pictures only, owner-thread receive/decode.
 * Live HEVC completion only during quiet output service; never EOS. Startup is unchanged. */
#include <libavcodec/avcodec.h>
#if defined(LETSASSIST_OUTPUT_VALIDATED_FIXTURE)
/* Local test executable only: omit the optional selection at creation. The
 * production FFmpeg library and live-completion API are used unchanged. */
#undef AV_CODEC_FLAG_LOW_DELAY
#define AV_CODEC_FLAG_LOW_DELAY 0
#endif
#include "../native/macos/letsassist_encoder.c"
#include <assert.h>
#include <pthread.h>
#include <time.h>
typedef struct { pthread_mutex_t lock; pthread_cond_t cv; unsigned count; } Wake;
static void wake(void *context) {
    Wake *w=context;pthread_mutex_lock(&w->lock);w->count++;
    pthread_cond_signal(&w->cv);pthread_mutex_unlock(&w->lock);
}
static int64_t last_pts;
static unsigned packets, decoded, traces, keys;
static unsigned width, height;
static CVPixelBufferRef make_surface(const uint8_t *pixels) {
    CFMutableDictionaryRef options=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFDictionaryRef empty=CFDictionaryCreate(NULL,NULL,NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(options,kCVPixelBufferIOSurfacePropertiesKey,empty);CFRelease(empty);
    CVPixelBufferRef p=NULL;
    assert(!CVPixelBufferCreate(NULL,width,height,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,options,&p));CFRelease(options);
    CVBufferSetAttachment(p,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_601_4,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(p,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(p,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_sRGB,kCVAttachmentMode_ShouldPropagate);
    assert(!CVPixelBufferLockBaseAddress(p,0));
    assert(!ARGBToNV12(pixels,width*4,CVPixelBufferGetBaseAddressOfPlane(p,0),CVPixelBufferGetBytesPerRowOfPlane(p,0),
        CVPixelBufferGetBaseAddressOfPlane(p,1),CVPixelBufferGetBytesPerRowOfPlane(p,1),width,height));
    CVPixelBufferUnlockBaseAddress(p,0);
    return p;
}
static int send_surface(MacEncoder *e,const uint8_t *pixels,int64_t pts,unsigned key) {
    CVPixelBufferRef p=make_surface(pixels);
    int r=la_ffmpeg_send_cvpixelbuffer(e,p,pts,key);CVPixelBufferRelease(p);return r;
}
static void output(MacEncoder *e, AVCodecContext *decoder) {
    const uint8_t *data;uint32_t bytes,key;int64_t pts;int r;
    AVFrame *frame=av_frame_alloc();assert(frame);
    while((r=la_ffmpeg_receive(e,&data,&bytes,&pts,&key))==0) {
        assert(data && bytes && pts>last_pts);last_pts=pts;packets++;keys+=key!=0;
        LAVTOutputTrace trace;
        assert(la_ffmpeg_output_trace(e,&trace,sizeof(trace))==0);
        assert(trace.submitted_us<=trace.ready_us && trace.ready_us<=trace.extracted_us &&
               trace.extracted_us<=trace.received_us);traces++;
        AVPacket *packet=av_packet_alloc();assert(packet);
        assert(av_new_packet(packet,bytes)==0);memcpy(packet->data,data,bytes);packet->pts=pts;
        assert(avcodec_send_packet(decoder,packet)==0);av_packet_free(&packet);
        while((r=avcodec_receive_frame(decoder,frame))==0) {
            assert(frame->width==(int)width && frame->height==(int)height);
            decoded++;av_frame_unref(frame);
        }
        assert(r==AVERROR(EAGAIN) || r==AVERROR_EOF);
    }
    assert(r==1 || r==2);av_frame_free(&frame);
}
static void *wrong_owner(void *context) {
    assert(la_ffmpeg_complete_idle(context)==-1);
    return NULL;
}
int main(int argc, char **argv) {
    assert(sizeof(LAVTOutputTrace)==48);
    int validated=argc==2 && !strcmp(argv[1],"validated");
    const char *mode=validated?"validated-selection":"low-latency-selection";
    width=validated?2304:1280;height=validated?1440:720;
    const unsigned stride=width*4;
    size_t size=(size_t)stride*height;uint8_t *pixels=malloc(size);assert(pixels);
    memset(pixels,0,size);
    for(unsigned cycle=0;cycle<5;cycle++) {
        Wake w={PTHREAD_MUTEX_INITIALIZER,PTHREAD_COND_INITIALIZER,0};
        void *handle=NULL;char error[512]={0};
        CVPixelBufferRef initial=validated?make_surface(pixels):NULL;
        int r=validated?la_ffmpeg_open_cvpixelbuffer(1,initial,width,height,30,1,6000000,&handle,error,sizeof(error)):
            la_ffmpeg_open_codec(1,NULL,width,height,30,1,6000000,&handle,error,sizeof(error));
        if(initial)CVPixelBufferRelease(initial);
        if(r)fprintf(stderr,"OPEN FAILED: %s\n",error);
        assert(r==0 && handle);MacEncoder *e=handle;
        assert(!e->codec->max_b_frames && e->codec->gop_size==INT_MAX);
        assert(la_ffmpeg_output_notify(e,wake,&w)==0);
        AVCodecContext *decoder=avcodec_alloc_context3(avcodec_find_decoder(AV_CODEC_ID_HEVC));
        assert(decoder && avcodec_open2(decoder,decoder->codec,NULL)==0);
        last_pts=-1;packets=decoded=traces=keys=0;
        int64_t final_input=0, final_sent_us=0;
        for(unsigned f=0;f<50;f++) {
            for(unsigned y=0;y<height;y++)for(unsigned x=0;x<width;x++) {
                uint8_t gray=32+((x+f*11)/8+(y+f*3)/8)%192;
                uint8_t *p=pixels+((size_t)y*width+x)*4;p[0]=p[1]=p[2]=gray;p[3]=255;
            }
            final_input=42000000+(av_gettime_relative()-e->clock_origin_us)/1000;
            if(!f)final_input=42000000;
            final_sent_us=av_gettime_relative();
            r=validated?send_surface(e,pixels,final_input,f==0 || f==25):
                la_ffmpeg_send(e,pixels,size,stride,final_input,f==0 || f==25);
            if(r==1){output(e,decoder);r=validated?send_surface(e,pixels,final_input,f==0 || f==25):
                la_ffmpeg_send(e,pixels,size,stride,final_input,f==0 || f==25);}
            assert(r==0);
            if(!validated)av_usleep(34000);
            if(!validated || f<40)output(e,decoder);
        }
        unsigned before=packets;
        pthread_t other;assert(!pthread_create(&other,NULL,wrong_owner,e));
        assert(!pthread_join(other,NULL));
        LAVTLiveOutputStatistics continuous;
        assert(!la_ffmpeg_live_output(e,&continuous,sizeof(continuous)));
        assert(!continuous.idle_completions);
        /* Two seconds without captured input; same bounded retained mechanism.
         * Wake->receive is triggered promptly on ready output. */
        int64_t deadline=av_gettime_relative()+2000000, final_latency_us=0;
        if(last_pts>=final_input)final_latency_us=av_gettime_relative()-final_sent_us;
        while(av_gettime_relative()<deadline) {
            {
                pthread_mutex_lock(&w.lock);
                struct timespec timeout;clock_gettime(CLOCK_REALTIME,&timeout);
                timeout.tv_nsec+=34000000;
                if(timeout.tv_nsec>=1000000000){timeout.tv_sec++;timeout.tv_nsec-=1000000000;}
                pthread_cond_timedwait(&w.cv,&w.lock,&timeout);pthread_mutex_unlock(&w.lock);
            }
            assert(la_ffmpeg_complete_idle(e)>=0);
            output(e,decoder);
            if(!final_latency_us && last_pts>=final_input)
                final_latency_us=av_gettime_relative()-final_sent_us;
        }
        assert(last_pts>=final_input && decoded>=45 && traces==packets && keys==2);
        /* Ready native output must be empty; pending VT internal pictures may
         * remain and are reported separately, not credited as ready output. */
        AVPacket *check=av_packet_alloc();assert(check);
        int pending_ready=av_letsassist_vt_receive_pending(e->codec,check);
        assert(pending_ready==AVERROR(EAGAIN));
        printf("Idle ready native packet remaining after %s path: %d\n", mode, pending_ready==0);
        av_packet_free(&check);
        LAVTEncoderStatistics stats;assert(av_letsassist_vt_statistics(e->codec,&stats,sizeof(stats))==0);
        assert(!stats.callback_errors && !stats.dropped && stats.accepted_bps==6000000);
        assert(!stats.pending);
        LAVTLiveOutputStatistics live;assert(!la_ffmpeg_live_output(e,&live,sizeof(live)));
        assert(!live.idle_errors);
        assert(final_latency_us>0 && final_latency_us<200000);
        /* A device may naturally deliver every callback even without the
         * optional selection. Do not claim or require native held work then;
         * the physical Intel regression must exercise that hardware case. */
        if(validated)assert(!live.low_latency_requested);
        printf("Sparse final output latency=%lld us mode=%s\n",(long long)final_latency_us,mode);
        printf("Live output requested/created=%llu/%llu idle calls/pictures=%llu/%llu max=%llu us\n",
            (unsigned long long)live.low_latency_requested,(unsigned long long)live.low_latency_created,
            (unsigned long long)live.idle_completions,(unsigned long long)live.idle_completed_pictures,
            (unsigned long long)live.idle_max_us);
        assert(w.count>0);
        printf("PASS output mode=%s cycle=%u packets=%u decoded=%u idle_packets=%u notifications=%u pending_inside_VT=%llu last_pts=%lld last_input=%lld\n",
               mode,cycle+1,packets,decoded,packets-before,w.count,
               (unsigned long long)stats.pending,(long long)last_pts,(long long)final_input);
        /* Re-enter the same live stream after quiet completion; EOS would
         * reject this input or prevent the following keyframe from decoding. */
        final_input+=5000;
        assert(!(validated?send_surface(e,pixels,final_input,1):
            la_ffmpeg_send(e,pixels,size,stride,final_input,1)));
        deadline=av_gettime_relative()+2000000;
        while(last_pts<final_input && av_gettime_relative()<deadline) {
            output(e,decoder);assert(la_ffmpeg_complete_idle(e)>=0);av_usleep(10000);
        }
        assert(last_pts>=final_input);
        assert(la_ffmpeg_output_notify(e,NULL,NULL)==0);
        assert(la_ffmpeg_drain(e)==0);output(e,decoder);
        assert(av_letsassist_vt_statistics(e->codec,&stats,sizeof(stats))==0);
        assert(!stats.pending && stats.nodes_allocated==stats.nodes_freed);
        la_ffmpeg_close(e);avcodec_free_context(&decoder);
        pthread_cond_destroy(&w.cv);pthread_mutex_destroy(&w.lock);
    }
    void *bad=NULL;char error[512]={0};
    assert(la_ffmpeg_open_codec(99,NULL,width,height,30,1,6000000,&bad,error,sizeof(error))==-1 && !bad);
    free(pixels);puts("PASS output ordering, decoded pictures, idle servicing, keyframe requests, five reopen/cleanup cycles, invalid codec");
    return 0;
}
