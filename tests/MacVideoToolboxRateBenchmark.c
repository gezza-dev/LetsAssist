/* Phase 0: isolated native VT benchmark, never linked into the application.
 * Synthetic NV12, production 7.1.1 native settings. Serial explicitly completes
 * each picture; async has at most 16 outstanding pictures. No desktop/TCC. */
#include <VideoToolbox/VideoToolbox.h>
#include <CoreVideo/CoreVideo.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <limits.h>

#define COUNT 180
#define W 2304
#define H 1440
#define MAX_PENDING 16
static uint64_t now_us(void) {
    static mach_timebase_info_data_t t;
    if (!t.denom) mach_timebase_info(&t);
    return (uint64_t)((long double)mach_absolute_time()*t.numer/t.denom/1000);
}
typedef struct State State;
typedef struct {State *s;uint64_t submitted,latency;unsigned index;} Frame;
struct State {
    pthread_mutex_t lock;
    unsigned submitted,callbacks,valid,dropped,errors,peak;
    uint64_t bytes,first,last,last_pts;
    Frame frames[COUNT];
};
static void output(void *opaque,void *ref,OSStatus status,VTEncodeInfoFlags flags,CMSampleBufferRef sample) {
    State *s=opaque;Frame *f=ref;uint64_t tick=now_us();
    pthread_mutex_lock(&s->lock);
    s->callbacks++;
    if (f) f->latency=tick-f->submitted;
    if(status) s->errors++;
    if(flags&kVTEncodeInfo_FrameDropped) s->dropped++;
    if(sample && !status && !(flags&kVTEncodeInfo_FrameDropped)) {
        s->valid++;s->bytes+=CMSampleBufferGetTotalSampleSize(sample);
        if(!s->first)s->first=tick;s->last=tick;
        CMTime pts=CMSampleBufferGetPresentationTimeStamp(sample);
        if(CMTIME_IS_NUMERIC(pts)) {
            uint64_t v=(uint64_t)(CMTimeGetSeconds(pts)*1000000+0.5);
            if(v>s->last_pts)s->last_pts=v;
        }
    }
    pthread_mutex_unlock(&s->lock);
}
static unsigned pending(State *s) {
    pthread_mutex_lock(&s->lock);
    unsigned n=s->submitted>=s->callbacks?s->submitted-s->callbacks:0;
    pthread_mutex_unlock(&s->lock);return n;
}
static int property(VTCompressionSessionRef s,CFStringRef key,CFTypeRef value) {
    OSStatus r=VTSessionSetProperty(s,key,value);
    char name[128]={0};CFStringGetCString(key,name,sizeof(name),kCFStringEncodingUTF8);
    printf("property %s status=%d\n",name,(int)r);return r;
}
static int number(VTCompressionSessionRef s,CFStringRef key,int value) {
    CFNumberRef n=CFNumberCreate(NULL,kCFNumberIntType,&value);
    int r=property(s,key,n);CFRelease(n);return r;
}
static CVPixelBufferRef picture(unsigned n) {
    CFMutableDictionaryRef opts=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFDictionaryRef surface=CFDictionaryCreate(NULL,NULL,NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(opts,kCVPixelBufferIOSurfacePropertiesKey,surface);CFRelease(surface);
    CVPixelBufferRef p=NULL;CVReturn r=CVPixelBufferCreate(NULL,W,H,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,opts,&p);CFRelease(opts);
    if(r)return NULL;
    CVBufferSetAttachment(p,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_601_4,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(p,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(p,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_sRGB,kCVAttachmentMode_ShouldPropagate);
    if(CVPixelBufferLockBaseAddress(p,0)){CVPixelBufferRelease(p);return NULL;}
    unsigned char *y=CVPixelBufferGetBaseAddressOfPlane(p,0),*uv=CVPixelBufferGetBaseAddressOfPlane(p,1);
    size_t stride=CVPixelBufferGetBytesPerRowOfPlane(p,0),uvstride=CVPixelBufferGetBytesPerRowOfPlane(p,1);
    unsigned left=(n*13)%(W-600),top=(n*7)%(H-400);
    for(unsigned row=0;row<H;row++) {
        memset(y+row*stride,32+(row/16)%32,W);
        if(row>=top && row<top+400) {
            memset(y+row*stride+left,(row%16<2)?220:140,600);
        }
    }
    memset(uv,128,uvstride*H/2);CVPixelBufferUnlockBaseAddress(p,0);return p;
}
static int compare(const void *a,const void *b) {
    uint64_t x=*(const uint64_t*)a,y=*(const uint64_t*)b;return(x>y)-(x<y);
}
int main(int argc,char **argv) {
    setvbuf(stdout,NULL,_IOLBF,0);
    if(argc!=3 || (strcmp(argv[1],"h264") && strcmp(argv[1],"hevc")) ||
       (strcmp(argv[2],"serial") && strcmp(argv[2],"async"))) return 2;
    int hevc=!strcmp(argv[1],"hevc"),serial=!strcmp(argv[2],"serial");
    printf("Phase0 native benchmark codec=%s mode=%s size=%dx%d target=2000000 nominal_fps=60 pictures=%d max_pending=%d\n",argv[1],argv[2],W,H,COUNT,serial?1:MAX_PENDING);
    puts("Unpaced synthetic input. Serial: CompleteFrames each picture. Async: submit/poll only until final observation; neither models ScreenCaptureKit or FFmpeg. CPU preparation is measured separately.");
    State state={0};pthread_mutex_init(&state.lock,NULL);VTCompressionSessionRef session=NULL;
    CFMutableDictionaryRef spec=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(spec,kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder,kCFBooleanTrue);
    /* Exact candidate baseline: low-latency encoder selection for H264 only. */
    if(!hevc)CFDictionarySetValue(spec,kVTVideoEncoderSpecification_EnableLowLatencyRateControl,kCFBooleanTrue);
    OSStatus r=VTCompressionSessionCreate(NULL,W,H,hevc?kCMVideoCodecType_HEVC:kCMVideoCodecType_H264,spec,NULL,NULL,output,&state,&session);CFRelease(spec);
    if(r){printf("RESULT unavailable create_status=%d\n",(int)r);pthread_mutex_destroy(&state.lock);return 1;}
    int bad=0;
    bad|=property(session,kVTCompressionPropertyKey_RealTime,kCFBooleanTrue);
    bad|=property(session,kVTCompressionPropertyKey_AllowFrameReordering,kCFBooleanFalse);
    bad|=property(session,kVTCompressionPropertyKey_ProfileLevel,hevc?kVTProfileLevel_HEVC_Main_AutoLevel:kVTProfileLevel_H264_High_AutoLevel);
    bad|=number(session,kVTCompressionPropertyKey_AverageBitRate,2000000);
    bad|=number(session,kVTCompressionPropertyKey_ExpectedFrameRate,60);
    bad|=number(session,kVTCompressionPropertyKey_MaxKeyFrameInterval,INT_MAX);
    /* Optional speed property: rejected settings are reported, never hidden. */
    property(session,kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality,kCFBooleanTrue);
    OSStatus prepared=VTCompressionSessionPrepareToEncodeFrames(session);
    printf("prepare status=%d\n",(int)prepared);bad|=prepared;
    CFTypeRef hw=NULL;OSStatus hwr=VTSessionCopyProperty(session,kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,NULL,&hw);
    printf("hardware required=1 readback_status=%d active=%d (-1 unknown)\n",(int)hwr,hwr?-1:(hw==kCFBooleanTrue));if(hw)CFRelease(hw);
    if(bad){puts("RESULT unsupported configuration");VTCompressionSessionInvalidate(session);CFRelease(session);pthread_mutex_destroy(&state.lock);return 1;}
    uint64_t begin=now_us(),prep=0,send=0,sendmax=0,wait=0,waitmax=0;
    unsigned accepted=0;
    for(unsigned n=0;n<COUNT;n++) {
        uint64_t deadline=now_us()+3000000;
        while(pending(&state)>=(serial?1:MAX_PENDING) && now_us()<deadline)usleep(1000);
        if(pending(&state)>=(serial?1:MAX_PENDING)){puts("input guard: no callback progress for 3s at bounded capacity");break;}
        uint64_t tick=now_us();CVPixelBufferRef pixel=picture(n);prep+=now_us()-tick;
        if(!pixel){puts("allocation failed");break;}
        Frame *f=&state.frames[n];f->s=&state;f->index=n;f->submitted=now_us();
        pthread_mutex_lock(&state.lock);state.submitted++;unsigned live=state.submitted-state.callbacks;if(live>state.peak)state.peak=live;pthread_mutex_unlock(&state.lock);
        CMTime pts=CMTimeMake(n*17,1000);tick=now_us();
        r=VTCompressionSessionEncodeFrame(session,pixel,pts,CMTimeMake(17,1000),NULL,f,NULL);
        uint64_t cost=now_us()-tick;send+=cost;if(cost>sendmax)sendmax=cost;CVPixelBufferRelease(pixel);
        if(r){printf("send error=%d\n",(int)r);break;}accepted++;
        if(serial) {
            tick=now_us();r=VTCompressionSessionCompleteFrames(session,pts);
            cost=now_us()-tick;wait+=cost;if(cost>waitmax)waitmax=cost;
            if(r){printf("completion error=%d\n",(int)r);break;}
        }
    }
    uint64_t end_send=now_us();unsigned at_end=pending(&state);
    pthread_mutex_lock(&state.lock);unsigned valid_at_end=state.valid;pthread_mutex_unlock(&state.lock);
    uint64_t deadline=end_send+2000000;
    while(pending(&state) && now_us()<deadline)usleep(1000);
    printf("pause before final drain: pending_at_end=%u pending_after_2s=%u\n",at_end,pending(&state));
    uint64_t drain_start=now_us();r=VTCompressionSessionCompleteFrames(session,kCMTimeInvalid);uint64_t drain=now_us()-drain_start;
    VTCompressionSessionInvalidate(session);CFRelease(session);
    uint64_t latency[COUNT],sum=0;unsigned count=0;
    for(unsigned n=0;n<accepted;n++)if(state.frames[n].latency){latency[count++]=state.frames[n].latency;sum+=state.frames[n].latency;}
    qsort(latency,count,sizeof(*latency),compare);
    printf("RESULT accepted=%u callbacks=%u output=%u dropped=%u errors=%u peak_pending=%u payload_bytes=%llu send_phase_ms=%llu output_rate_during_send=%.2f fps final_pts_us=%llu\n",accepted,state.callbacks,state.valid,state.dropped,state.errors,state.peak,(unsigned long long)state.bytes,(unsigned long long)((end_send-begin)/1000),valid_at_end*1000000.0/(end_send-begin),(unsigned long long)state.last_pts);
    printf("TIMING preparation_average_us=%llu send_average/max_us=%llu/%llu complete_average/max_us=%llu/%llu callback_average/p50/p95/max_us=%llu/%llu/%llu/%llu final_drain_us=%llu status=%d\n",(unsigned long long)(prep/(accepted?accepted:1)),(unsigned long long)(send/(accepted?accepted:1)),(unsigned long long)sendmax,(unsigned long long)(wait/(accepted?accepted:1)),(unsigned long long)waitmax,(unsigned long long)(sum/(count?count:1)),(unsigned long long)(count?latency[count/2]:0),(unsigned long long)(count?latency[(count-1)*95/100]:0),(unsigned long long)(count?latency[count-1]:0),(unsigned long long)drain,(int)r);
    puts("No image saved. Callback latency includes native queue; pending does not prove ScreenCaptureKit pool exhaustion. No driver-call timeout is implemented here: launcher bounds the subprocess.");
    pthread_mutex_destroy(&state.lock);
    return (r || accepted!=COUNT || state.errors || state.dropped || state.valid!=accepted)?1:0;
}
