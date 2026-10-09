/* Synthetic GPU conversion/rendering tests. Never captures user screen. */
#include "../native/macos/letsassist_gpu_video.m"
#include <assert.h>
static CVPixelBufferRef pixels(OSType format,unsigned y, unsigned cb,unsigned cr,CFStringRef matrix) {
    CVPixelBufferRef b=NULL;
    assert(CVPixelBufferCreate(NULL,64,48,format,
        (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}},&b)==kCVReturnSuccess);
    CVPixelBufferLockBaseAddress(b,0);
    for(size_t row=0;row<48;row++)memset((uint8_t*)CVPixelBufferGetBaseAddressOfPlane(b,0)+row*CVPixelBufferGetBytesPerRowOfPlane(b,0),y,64);
    for(size_t row=0;row<24;row++)for(size_t x=0;x<64;x+=2) {
        uint8_t *p=(uint8_t*)CVPixelBufferGetBaseAddressOfPlane(b,1)+row*CVPixelBufferGetBytesPerRowOfPlane(b,1)+x;
        p[0]=cb;p[1]=cr;
    }
    CVPixelBufferUnlockBaseAddress(b,0);
    CVBufferSetAttachment(b,kCVImageBufferYCbCrMatrixKey,matrix,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(b,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(b,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_sRGB,kCVAttachmentMode_ShouldPropagate);
    return b;
}
static void sampleAt(LAGpuViewer *v,CVPixelBufferRef b,unsigned x,unsigned y,uint8_t *rgba) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:48 mipmapped:NO];
    d.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite|MTLTextureUsageRenderTarget;
    d.storageMode=MTLStorageModeShared;
    id<MTLTexture> texture=[v->device newTextureWithDescriptor:d];
    id<MTLCommandBuffer> command=[v->commands commandBuffer];
    [v renderBuffer:b toTexture:texture command:command];[command commit];[command waitUntilCompleted];
    assert(command.status==MTLCommandBufferStatusCompleted);
    [texture getBytes:rgba bytesPerRow:4 fromRegion:MTLRegionMake2D(x,y,1,1) mipmapLevel:0];
}
static void sample(LAGpuViewer *v,CVPixelBufferRef b,uint8_t *rgba) { sampleAt(v,b,32,24,rgba); }
static void pump(double seconds) {
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:seconds];
    while(until.timeIntervalSinceNow>0)[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];[NSApp finishLaunching];
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(60,60,400,300)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    char error[512]={0};void *handle=la_mac_gpu_video_create((__bridge void*)window.contentView,error,sizeof(error));
    assert(handle);LAGpuViewer *v=(__bridge LAGpuViewer*)handle;
    pthread_mutex_lock(&v->lock);v->inflight=YES;
    completeRenderLocked(v,v->generation-1);assert(v->inflight);
    completeRenderLocked(v,v->generation);assert(!v->inflight);
    pthread_mutex_unlock(&v->lock);
    puts("PASS render lifetime: callbacks from a retired epoch cannot release a new render");
    uint8_t a[4],b[4];
    CVPixelBufferRef black=pixels(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,16,128,128,kCVImageBufferYCbCrMatrix_ITU_R_601_4);
    CVPixelBufferRef white=pixels(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,235,128,128,kCVImageBufferYCbCrMatrix_ITU_R_601_4);
    sample(v,black,a);sample(v,white,b);
    printf("Limited neutral black=%u/%u/%u white=%u/%u/%u\n",a[0],a[1],a[2],b[0],b[1],b[2]);
    for(int c=0;c<3;c++)assert(a[c]<=2 && b[c]>=253);
    CVPixelBufferRef full=pixels(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,16,128,128,kCVImageBufferYCbCrMatrix_ITU_R_601_4);
    sample(v,full,a);for(int c=0;c<3;c++)assert(abs(a[c]-16)<=2);
    CVPixelBufferRef colored=pixels(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,120,90,160,kCVImageBufferYCbCrMatrix_ITU_R_601_4);
    sample(v,colored,a);
    CVBufferSetAttachment(colored,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    sample(v,colored,b);
    assert(abs(a[2]-b[2])>3 || abs(a[1]-b[1])>3 || abs(a[0]-b[0])>3);
    printf("PASS GPU: limited/full range, gray neutrality, explicit 601 vs 709 metadata\n");
    CVPixelBufferRef orientation=NULL;
    assert(CVPixelBufferCreate(NULL,64,48,kCVPixelFormatType_32BGRA,
      (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}},&orientation)==0);
    CVPixelBufferLockBaseAddress(orientation,0);
    for(int row=0;row<48;row++)for(int x=0;x<64;x++) {
      uint8_t *p=(uint8_t*)CVPixelBufferGetBaseAddress(orientation)+row*CVPixelBufferGetBytesPerRow(orientation)+x*4;
      p[0]=row<24?0:255;p[1]=0;p[2]=row<24?255:0;p[3]=255;
    }
    CVPixelBufferUnlockBaseAddress(orientation,0);
    /* The flipped AppKit backing layer presents texture bottom as view top. */
    sampleAt(v,orientation,32,47,a);sampleAt(v,orientation,32,0,b);
    printf("GPU orientation top=%u/%u/%u bottom=%u/%u/%u\n",a[0],a[1],a[2],b[0],b[1],b[2]);
    assert(a[2]>250 && a[0]<3 && b[0]>250 && b[2]<3);
    CVPixelBufferRelease(orientation);
    puts("PASS GPU orientation: source top/bottom and BGRA channels preserved");
    for(int cycle=0;cycle<5;cycle++) {
        /* Occluded viewer stores only the latest of a burst; no worker polling. */
        la_mac_gpu_video_reset(handle);
        for(int i=0;i<200;i++)assert(la_mac_gpu_video_submit(handle,colored));
        LAGpuVideoStats stats;la_mac_gpu_video_stats(handle,&stats);
        assert(stats.submitted==200 && stats.replaced==199 && stats.pending==1 && stats.enqueued==0 && stats.presented==0);
        LAGpuVideoDiagnostics diagnostic;
        assert(!la_mac_gpu_video_diagnostics(handle,&diagnostic,sizeof(diagnostic)-1));
        assert(la_mac_gpu_video_diagnostics(handle,&diagnostic,sizeof(diagnostic)));
        assert(diagnostic.mailbox_replaced==199 && diagnostic.render_started==0);
        assert(la_mac_gpu_video_diagnostics(handle,&diagnostic,sizeof(diagnostic)));
        assert(!diagnostic.mailbox_replaced && !diagnostic.render_started);
        [window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];pump(0.1);for(int retry=0;retry<20;retry++){la_mac_gpu_video_layout(handle,20,20,360,260,1);pump(0.02);}
        la_mac_gpu_video_stats(handle,&stats);
        printf("cycle=%d enqueued=%llu completed=%llu presented=%llu pending=%u inflight=%u failed=%u\n",cycle+1,stats.enqueued,stats.completed,stats.presented,stats.pending,stats.in_flight,stats.failed);
        assert(stats.enqueued>=1 && stats.completed>=1 && stats.presented<=stats.enqueued && !stats.failed);
        assert(![v->view hitTest:NSMakePoint(10,10)]);
        assert(v->view.frame.size.width==360 && v->layer.drawableSize.width==round(360*window.backingScaleFactor));
        la_mac_gpu_video_reset(handle);la_mac_gpu_video_stats(handle,&stats);
        assert(!stats.pending && !stats.presented && v->view.hidden);
        [window orderOut:nil];
    }
    pthread_mutex_lock(&v->lock);v->counters.failed=1;pthread_mutex_unlock(&v->lock);
    assert(!la_mac_gpu_video_submit(handle,colored));
    la_mac_gpu_video_layout(handle,20,20,360,260,1);
    assert(v->view.hidden);
    la_mac_gpu_video_reset(handle);assert(la_mac_gpu_video_submit(handle,colored));
    puts("PASS renderer error: reject submission, hide failed layer, reset for a new session");
    printf("PASS GPU: latest-only burst, 5 reset/reopen cycles, Retina layout, transparent hit testing, no stale counters\n");
    /* Arrival/completion pacing stays responsive across an on-screen geometry change.
       Tiny luma differences make frames distinct without a flashing fixture. */
    CVPixelBufferRef faint=pixels(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,119,90,160,kCVImageBufferYCbCrMatrix_ITU_R_601_4);
    CVBufferSetAttachment(faint,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    la_mac_gpu_video_reset(handle);
    [window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];pump(.1);
    double start=CACurrentMediaTime(),next=start;unsigned frames=0;
    while(CACurrentMediaTime()-start<3) {
      if(CACurrentMediaTime()>=next) {
        assert(la_mac_gpu_video_submit(handle,(frames++%2)?faint:colored));next+=1.0/60;
      }
      la_mac_gpu_video_layout(handle,20,20,frames<90?360:320,frames<90?260:240,1);
      [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.001]];
    }
    pump(.1);LAGpuVideoStats motion;la_mac_gpu_video_stats(handle,&motion);
    printf("Arrival/completion motion: submitted=%u enqueued=%llu presented=%llu skipped=%llu replaced=%llu\n",
      frames,motion.enqueued,motion.presented,motion.skipped,motion.replaced);
    assert(!motion.failed && motion.presented>frames*7/10);
    LAGpuVideoDiagnostics diagnostic;
    assert(la_mac_gpu_video_diagnostics(handle,&diagnostic,sizeof(diagnostic)));
    uint64_t intervals=0;for(int i=0;i<8;i++)intervals+=diagnostic.interval_bins[i];
    assert(intervals==diagnostic.interval_count);
    assert(diagnostic.shown==motion.presented && diagnostic.render_started==motion.enqueued+diagnostic.drawable_unavailable);
    assert(diagnostic.zero_time+diagnostic.drawable_unavailable==motion.skipped);
    assert(diagnostic.geometry_changes==2 && diagnostic.visibility_changes==1);
    assert(diagnostic.source_width==64 && diagnostic.source_height==48 && diagnostic.source_changes==1);
    assert(diagnostic.view_width==320 && diagnostic.view_height==240 && diagnostic.visible);
    assert(diagnostic.texture_width==diagnostic.drawable_width && diagnostic.scale_x==diagnostic.texture_width/64);
    assert(la_mac_gpu_video_diagnostics(handle,&diagnostic,sizeof(diagnostic)));
    assert(!diagnostic.shown && !diagnostic.geometry_changes && !diagnostic.interval_count);
    assert(diagnostic.view_width==320 && diagnostic.source_width==64);
    puts("PASS diagnostic windows: separate drops, interval histogram, geometry/scaling, capacity check, consume without changing legacy feedback");
    [window orderOut:nil];la_mac_gpu_video_layout(handle,20,20,320,240,0);
    la_mac_gpu_video_stats(handle,&motion);uint64_t enqueued=motion.enqueued;
    for(int j=0;j<50;j++)assert(la_mac_gpu_video_submit(handle,faint));
    pump(.1);la_mac_gpu_video_stats(handle,&motion);
    assert(motion.enqueued==enqueued && motion.pending);
    [window makeKeyAndOrderFront:nil];
    for(int j=0;j<20;j++){la_mac_gpu_video_layout(handle,20,20,320,240,1);pump(.01);}
    la_mac_gpu_video_stats(handle,&motion);assert(motion.enqueued>enqueued && !motion.failed);
    CVPixelBufferRelease(faint);
    puts("PASS arrival/completion pacing: continuous motion, geometry change, hidden idle, latest static frame on reveal");
    la_mac_gpu_video_reset(handle);
    LAGpuVideoStats resetStats;la_mac_gpu_video_stats(handle,&resetStats);
    assert(!resetStats.in_flight && !resetStats.pending);
    assert(la_mac_gpu_video_diagnostics(handle,&diagnostic,sizeof(diagnostic)));
    assert(!diagnostic.shown && !diagnostic.source_width && !diagnostic.geometry_changes);
    assert(la_mac_gpu_video_destroy(handle));
    CVPixelBufferRelease(black);CVPixelBufferRelease(white);CVPixelBufferRelease(full);CVPixelBufferRelease(colored);
    return 0;
}}
