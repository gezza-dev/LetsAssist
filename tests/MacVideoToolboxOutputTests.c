/* Callback output regression, synthetic pictures only, owner-thread receive/decode.
 * No CompleteFrames/EOS during the idle check. Retained startup is unchanged. */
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
            assert(frame->width==1280 && frame->height==720);
            decoded++;av_frame_unref(frame);
        }
        assert(r==AVERROR(EAGAIN) || r==AVERROR_EOF);
    }
    assert(r==1 || r==2);av_frame_free(&frame);
}
int main(void) {
    assert(sizeof(LAVTOutputTrace)==48);
    const char *mode="callback";
    const unsigned width=1280,height=720,stride=width*4;
    size_t size=(size_t)stride*height;uint8_t *pixels=malloc(size);assert(pixels);
    for(unsigned cycle=0;cycle<5;cycle++) {
        Wake w={PTHREAD_MUTEX_INITIALIZER,PTHREAD_COND_INITIALIZER,0};
        void *handle=NULL;char error[512]={0};
        int r=la_ffmpeg_open_codec(1,NULL,width,height,30,1,6000000,&handle,error,sizeof(error));
        if(r)fprintf(stderr,"OPEN FAILED: %s\n",error);
        assert(r==0 && handle);MacEncoder *e=handle;
        assert(!e->codec->max_b_frames && e->codec->gop_size==INT_MAX);
        assert(la_ffmpeg_output_notify(e,wake,&w)==0);
        AVCodecContext *decoder=avcodec_alloc_context3(avcodec_find_decoder(AV_CODEC_ID_HEVC));
        assert(decoder && avcodec_open2(decoder,decoder->codec,NULL)==0);
        last_pts=-1;packets=decoded=traces=keys=0;
        int64_t final_input=0;
        for(unsigned f=0;f<50;f++) {
            for(unsigned y=0;y<height;y++)for(unsigned x=0;x<width;x++) {
                uint8_t gray=32+((x+f*11)/8+(y+f*3)/8)%192;
                uint8_t *p=pixels+((size_t)y*width+x)*4;p[0]=p[1]=p[2]=gray;p[3]=255;
            }
            final_input=42000000+(av_gettime_relative()-e->clock_origin_us)/1000;
            if(!f)final_input=42000000;
            r=la_ffmpeg_send(e,pixels,size,stride,final_input,f==0 || f==25);
            if(r==1){output(e,decoder);r=la_ffmpeg_send(e,pixels,size,stride,final_input,f==0 || f==25);}
            assert(r==0);av_usleep(34000);output(e,decoder);
        }
        unsigned before=packets;
        /* Two seconds without captured input; same bounded retained mechanism.
         * Wake->receive is triggered promptly on ready output. */
        int64_t deadline=av_gettime_relative()+2000000;
        while(av_gettime_relative()<deadline) {
            {
                pthread_mutex_lock(&w.lock);
                struct timespec timeout;clock_gettime(CLOCK_REALTIME,&timeout);
                timeout.tv_nsec+=34000000;
                if(timeout.tv_nsec>=1000000000){timeout.tv_sec++;timeout.tv_nsec-=1000000000;}
                pthread_cond_timedwait(&w.cv,&w.lock,&timeout);pthread_mutex_unlock(&w.lock);
            }
            output(e,decoder);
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
        assert(w.count>0);
        printf("PASS output mode=%s cycle=%u packets=%u decoded=%u idle_packets=%u notifications=%u pending_inside_VT=%llu last_pts=%lld last_input=%lld\n",
               mode,cycle+1,packets,decoded,packets-before,w.count,
               (unsigned long long)stats.pending,(long long)last_pts,(long long)final_input);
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
