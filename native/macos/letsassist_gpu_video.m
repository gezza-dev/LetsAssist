/* macOS 12.3 GPU viewer. Core Image performs metadata-aware conversion/scaling
 * on a Metal command buffer. There is no CPU pixel transfer in this path. */
#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CATransaction.h>
#include <pthread.h>
#include <fenv.h>
#include <stddef.h>
#include "letsassist_gpu_video.h"

@interface LAVideoView : NSView
@end
@implementation LAVideoView
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)p { (void)p;return nil; }
- (BOOL)acceptsFirstResponder { return NO; }
@end

@interface LAGpuViewer : NSObject {
@public
    LAVideoView *view;
    CAMetalLayer *layer;
    id<MTLDevice> device;
    id<MTLCommandQueue> commands;
    CIContext *context;
    dispatch_queue_t queue;
    dispatch_group_t callbacks;
    pthread_mutex_t lock;
    CVPixelBufferRef pending,lastFrame;
    uint64_t pendingAt,lastAt,pendingSerial,lastSerial,presentedSerial,generation;
    uint64_t attemptSerial,nextRetryUs;uint32_t attempts;
    NSRect lastRect;double lastScale;
    double previousPresented;
    BOOL scheduled, inflight, visible, stopped, retry;
    LAGpuVideoStats counters;
    LAGpuVideoDiagnostics diagnostics;uint64_t diagnosticStart;
}
- (void)wakeLocked;
- (void)renderLatest;
- (void)reset;
- (void)renderBuffer:(CVPixelBufferRef)buffer toTexture:(id<MTLTexture>)texture command:(id<MTLCommandBuffer>)command;
@end
/* Old GPU callbacks must not release a new session's in-flight render. */
static void completeRenderLocked(LAGpuViewer *v,uint64_t epoch) {
    if(epoch==v->generation && !v->stopped)v->inflight=NO;
}
static uint64_t hostUs(void) { return (uint64_t)(CACurrentMediaTime()*1000000.0); }
@implementation LAGpuViewer
- (instancetype)init {
    if((self=[super init])) {
        pthread_mutex_init(&lock,NULL);
        callbacks=dispatch_group_create();
        queue=dispatch_queue_create("org.letsassist.gpu-viewer",DISPATCH_QUEUE_SERIAL);
        diagnosticStart=hostUs();
        device=MTLCreateSystemDefaultDevice();
        if(!device)return self;
        commands=[device newCommandQueue];
        context=[CIContext contextWithMTLDevice:device options:@{kCIContextCacheIntermediates:@NO}];
        view=[[LAVideoView alloc] initWithFrame:NSMakeRect(0,0,1,1)];
        layer=[CAMetalLayer layer];layer.device=device;
        layer.pixelFormat=MTLPixelFormatBGRA8Unorm;
        layer.framebufferOnly=NO;layer.maximumDrawableCount=2;
        layer.allowsNextDrawableTimeout=YES;
        CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        layer.colorspace=color;CGColorSpaceRelease(color);
        view.wantsLayer=YES;view.layer=layer;view.hidden=YES;
    }
    return self;
}
- (void)dealloc {
    if(pending)CVPixelBufferRelease(pending);
    if(lastFrame)CVPixelBufferRelease(lastFrame);
    pthread_mutex_destroy(&lock);
}
/* Caller holds lock. One wake, one pending frame and at most one GPU command. */
- (void)wakeLocked {
    /* Let a newly attached layer reach a later composition transaction.
     * Retry static content on GUI ticks, not in a busy renderer loop. */
    if(pendingSerial==attemptSerial && attempts>=10)return;
    if(retry && hostUs()<nextRetryUs)return;
    if(!scheduled && !inflight && pending && visible && !stopped && !counters.failed) {
        scheduled=YES;
        dispatch_async(queue,^{ @autoreleasepool { [self renderLatest]; } });
    }
}
- (void)renderLatest {
    fenv_t saved;feholdexcept(&saved);
    pthread_mutex_lock(&lock);scheduled=NO;
    if(stopped || !visible || counters.failed || !pending || inflight) {
        pthread_mutex_unlock(&lock);fesetenv(&saved);return;
    }
    CVPixelBufferRef buffer=pending;pending=NULL;
    uint64_t stamp=pendingAt,decodedAt=lastAt,epoch=generation,serial=pendingSerial;inflight=YES;retry=NO;
    if(attemptSerial!=serial){attemptSerial=serial;attempts=0;}
    uint32_t attempt=++attempts;
    pthread_mutex_unlock(&lock);
    uint64_t startedAt=hostUs();
    id<CAMetalDrawable> drawable=[layer nextDrawable];
    uint64_t acquiredAt=hostUs();
    pthread_mutex_lock(&lock);
    if(epoch==generation && !stopped) {
        diagnostics.render_started++;
        uint64_t wait=startedAt>=stamp?startedAt-stamp:0;
        diagnostics.render_wait_total_us+=wait;
        if(wait>diagnostics.render_wait_max_us)diagnostics.render_wait_max_us=wait;
        wait=acquiredAt-startedAt;diagnostics.drawable_wait_total_us+=wait;
        if(wait>diagnostics.drawable_wait_max_us)diagnostics.drawable_wait_max_us=wait;
        double width=CVPixelBufferGetWidth(buffer),height=CVPixelBufferGetHeight(buffer);
        if(width!=diagnostics.source_width || height!=diagnostics.source_height)diagnostics.source_changes++;
        diagnostics.source_width=width;diagnostics.source_height=height;
        if(drawable) {
            diagnostics.texture_width=drawable.texture.width;diagnostics.texture_height=drawable.texture.height;
            diagnostics.scale_x=diagnostics.texture_width/width;diagnostics.scale_y=diagnostics.texture_height/height;
        }
    }
    pthread_mutex_unlock(&lock);
    if(!drawable) {
        pthread_mutex_lock(&lock);
        completeRenderLocked(self,epoch);
        if(epoch==generation && !stopped) {
            /* Keep the last static image across an occlusion/timeout. A GUI
             * visibility/layout update or a new submission wakes it again. */
            if(!pending){pending=buffer;buffer=NULL;pendingAt=stamp;}
            else counters.replaced++;
            counters.skipped++;diagnostics.drawable_unavailable++;retry=attempt<10;nextRetryUs=hostUs()+100000;
        }
        pthread_mutex_unlock(&lock);
        if(buffer)CVPixelBufferRelease(buffer);
        fesetenv(&saved);return;
    }
    id<MTLCommandBuffer> command=[commands commandBuffer];
    if(!command) {
        pthread_mutex_lock(&lock);
        if(epoch==generation && !stopped)counters.failed=1;completeRenderLocked(self,epoch);
        pthread_mutex_unlock(&lock);CVPixelBufferRelease(buffer);fesetenv(&saved);return;
    }
    @try {
        [self renderBuffer:buffer toTexture:drawable.texture command:command];
    } @catch(NSException *error) {
        fprintf(stderr,"GPU viewer conversion failed: %s\n",error.reason.UTF8String);
        pthread_mutex_lock(&lock);
        if(epoch==generation && !stopped)counters.failed=1;completeRenderLocked(self,epoch);
        pthread_mutex_unlock(&lock);CVPixelBufferRelease(buffer);
        fesetenv(&saved);return;
    }
    uint64_t age=(hostUs()-stamp)/1000;
    pthread_mutex_lock(&lock);
    BOOL stale=epoch!=generation || stopped || !visible;
    if(!stale) {
        counters.enqueued++;counters.last_queue_ms=age;
        if(age>counters.max_queue_ms)counters.max_queue_ms=age;
    }
    pthread_mutex_unlock(&lock);
    if(stale) {
        pthread_mutex_lock(&lock);completeRenderLocked(self,epoch);[self wakeLocked];pthread_mutex_unlock(&lock);
        CVPixelBufferRelease(buffer);fesetenv(&saved);return;
    }
    dispatch_group_enter(callbacks);dispatch_group_enter(callbacks);
    [drawable addPresentedHandler:^(id<MTLDrawable> shown) {
        double time=shown.presentedTime;
        pthread_mutex_lock(&self->lock);
        if(epoch==self->generation && !self->stopped) {
            if(time>0 && serial>self->presentedSerial) {
                self->presentedSerial=serial;self->counters.presented++;self->diagnostics.shown++;
                uint64_t interval=self->previousPresented>0?(uint64_t)((time-self->previousPresented)*1000000):0;
                self->counters.last_present_interval_us=interval;
                if(interval>self->counters.max_present_interval_us)self->counters.max_present_interval_us=interval;
                if(self->previousPresented>0 && time>=self->previousPresented) {
                    self->diagnostics.interval_count++;self->diagnostics.interval_total_us+=interval;
                    if(interval>self->diagnostics.interval_max_us)self->diagnostics.interval_max_us=interval;
                    const uint64_t limits[]={8333,16667,25000,33333,50000,100000,250000};
                    unsigned bin=0;while(bin<7 && interval>limits[bin])bin++;
                    self->diagnostics.interval_bins[bin]++;
                }
                self->previousPresented=time;
                uint64_t delay=time*1000000>=stamp?(uint64_t)(time*1000000-stamp)/1000:age;
                uint64_t delayUs=time*1000000>=decodedAt?(uint64_t)(time*1000000-decodedAt):age*1000;
                self->diagnostics.present_delay_total_us+=delayUs;
                if(delayUs>self->diagnostics.present_delay_max_us)self->diagnostics.present_delay_max_us=delayUs;
                self->counters.last_queue_ms=delay;
                if(delay>self->counters.max_queue_ms)self->counters.max_queue_ms=delay;
            } else if(time==0){
                self->counters.skipped++;self->diagnostics.zero_time++;
                if(serial==self->lastSerial){self->retry=attempt<10;self->nextRetryUs=hostUs()+100000;}
            }
        }
        pthread_mutex_unlock(&self->lock);dispatch_group_leave(self->callbacks);
    }];
    [command addCompletedHandler:^(id<MTLCommandBuffer> done) {
        pthread_mutex_lock(&self->lock);
        completeRenderLocked(self,epoch);
        if(epoch==self->generation && !self->stopped) {
            self->counters.completed++;
            if(done.status==MTLCommandBufferStatusError)self->counters.failed=1;
            uint64_t us=done.GPUEndTime>=done.GPUStartTime?(done.GPUEndTime-done.GPUStartTime)*1000000:0;
            self->counters.gpu_total_us+=us;
            if(us>self->counters.max_gpu_us)self->counters.max_gpu_us=us;
        }
        [self wakeLocked];pthread_mutex_unlock(&self->lock);
        CVPixelBufferRelease(buffer);dispatch_group_leave(self->callbacks);
    }];
    [command presentDrawable:drawable];[command commit];
    fesetenv(&saved);
}
- (void)renderBuffer:(CVPixelBufferRef)buffer toTexture:(id<MTLTexture>)texture command:(id<MTLCommandBuffer>)command {
    CFDictionaryRef attachments=CVBufferCopyAttachments(buffer,kCVAttachmentMode_ShouldPropagate);
    CGColorSpaceRef inputColor=attachments?CVImageBufferCreateColorSpaceFromAttachments(attachments):NULL;
    if(attachments)CFRelease(attachments);
    /* Missing primaries/TRC use the documented SDR desktop fallback, never a
     * resolution heuristic. Valid attachments are not overwritten. */
    if(!inputColor)inputColor=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CIImage *image=[CIImage imageWithCVPixelBuffer:buffer options:@{kCIImageColorSpace:(__bridge id)inputColor}];
    CGColorSpaceRelease(inputColor);
    /* Core Image uses a bottom-left origin. AppKit flips the backing layer of
     * this flipped view; avoid a second flip of the pixels. */
    CGAffineTransform scale=CGAffineTransformMakeScale(
        (double)texture.width/CVPixelBufferGetWidth(buffer),
        (double)texture.height/CVPixelBufferGetHeight(buffer));
    image=[image imageByApplyingTransform:scale];
    [context render:image toMTLTexture:texture commandBuffer:command
        bounds:CGRectMake(0,0,texture.width,texture.height) colorSpace:layer.colorspace];
}
- (void)reset {
    pthread_mutex_lock(&lock);generation++;visible=NO;
    if(pending){CVPixelBufferRelease(pending);pending=NULL;}
    if(lastFrame){CVPixelBufferRelease(lastFrame);lastFrame=NULL;}
    counters=(LAGpuVideoStats){0};diagnostics=(LAGpuVideoDiagnostics){0};diagnosticStart=hostUs();previousPresented=0;presentedSerial=lastSerial=pendingSerial=attemptSerial=0;attempts=0;nextRetryUs=0;retry=NO;
    pthread_mutex_unlock(&lock);
    /* Queue barrier prevents submission of an old render after return. GPU
     * callbacks retain this object but epoch checks suppress stale counters. */
    dispatch_sync(queue,^{});
    pthread_mutex_lock(&lock);inflight=NO;scheduled=NO;pthread_mutex_unlock(&lock);
    view.hidden=YES;
    /* A Metal drawable can keep the last presented image even after hiding.
     * Give the new session a clean layer so reopening never exposes it. Old
     * commands retain their drawable and retire under the previous epoch. */
    CAMetalLayer *fresh=[CAMetalLayer layer];fresh.device=device;
    fresh.pixelFormat=layer.pixelFormat;fresh.framebufferOnly=NO;
    fresh.maximumDrawableCount=2;fresh.allowsNextDrawableTimeout=YES;
    fresh.colorspace=layer.colorspace;
    NSView *parent=view.superview;
    LAVideoView *next=[[LAVideoView alloc] initWithFrame:NSMakeRect(0,0,1,1)];
    next.wantsLayer=YES;next.layer=fresh;next.hidden=YES;
    [view removeFromSuperview];view=next;layer=fresh;
    [parent addSubview:view positioned:NSWindowBelow relativeTo:nil];
    lastRect=NSZeroRect;lastScale=0;
}
@end
void *la_mac_gpu_video_create(void *host,char *error,uint32_t capacity) {
    if(![NSThread isMainThread] || !host){snprintf(error,capacity,"GPU view requires main-thread host");return NULL;}
    fenv_t saved;feholdexcept(&saved);
    LAGpuViewer *v=nil;
    @try { v=[[LAGpuViewer alloc] init]; }
    @catch(NSException *exception) {
        snprintf(error,capacity,"Metal setup: %s",exception.reason.UTF8String);
        fesetenv(&saved);return NULL;
    }
    if(!v->device || !v->commands || !v->context) {
        snprintf(error,capacity,"Metal renderer unavailable");fesetenv(&saved);return NULL;
    }
    NSView *parent=(__bridge NSView*)host;
    [parent addSubview:v->view positioned:NSWindowBelow relativeTo:nil];
    fprintf(stderr,"GPU viewer: Metal/CoreImage, mailbox=1, in-flight=1, arrival/completion pacing, presentedTime callbacks; device=%s\n",v->device.name.UTF8String);
    fesetenv(&saved);return (__bridge_retained void*)v;
}
void la_mac_gpu_video_layout(void *handle,double x,double y,double w,double h,uint32_t show) {
    if(!handle || ![NSThread isMainThread])return;
    LAGpuViewer *v=(__bridge LAGpuViewer*)handle;
    NSView *parent=v->view.superview;
    /* LCL BringToFront rebuilds native child order and moves unknown views to
     * the end. Keep video below the original controls after each such update. */
    NSView *bottom=parent.subviews.firstObject;
    if(bottom && bottom!=v->view)
        [parent addSubview:v->view positioned:NSWindowBelow relativeTo:bottom];
    if(!parent.isFlipped)y=parent.bounds.size.height-y-h;
    NSRect rect=NSMakeRect(x,y,w,h);
    double scale=parent.window.backingScaleFactor;if(scale<=0)scale=1;
    BOOL showNow=show && w>0 && h>0 && parent.window.isVisible &&
        !parent.window.isMiniaturized && parent.window.isOnActiveSpace;
    pthread_mutex_lock(&v->lock);
    v->diagnostics.layout_calls++;
    BOOL geometry=!NSEqualRects(v->lastRect,rect) || v->lastScale!=scale;
    showNow=showNow && !v->counters.failed;
    BOOL changed=geometry || v->visible!=showNow;
    if(geometry)v->diagnostics.geometry_changes++;
    if(v->visible!=showNow)v->diagnostics.visibility_changes++;
    v->diagnostics.view_x=x;v->diagnostics.view_y=y;
    v->diagnostics.view_width=w;v->diagnostics.view_height=h;v->diagnostics.contents_scale=scale;
    v->diagnostics.drawable_width=round(w*scale);v->diagnostics.drawable_height=round(h*scale);
    v->diagnostics.visible=showNow;
    if(changed){v->attemptSerial=0;v->attempts=0;v->nextRetryUs=0;}
    v->visible=showNow;
    BOOL visible=v->visible;
    if(visible && !v->pending && v->lastFrame &&
       (changed || (!v->inflight && v->retry && hostUs()>=v->nextRetryUs))) {
        v->pending=CVPixelBufferRetain(v->lastFrame);v->pendingAt=hostUs();v->pendingSerial=v->lastSerial;
    }
    v->lastRect=rect;v->lastScale=scale;
    pthread_mutex_unlock(&v->lock);
    if(changed) {
        [CATransaction begin];[CATransaction setDisableActions:YES];
        v->view.frame=rect;v->layer.contentsScale=scale;
        v->layer.drawableSize=CGSizeMake(round(w*scale),round(h*scale));
        v->view.hidden=!visible;[CATransaction commit];
        /* Register a new/revealed layer before its first drawable is submitted.
         * A static desktop otherwise has no later frame to retry after the
         * main run loop eventually commits the attachment transaction. */
        [CATransaction flush];
    }
    pthread_mutex_lock(&v->lock);[v wakeLocked];pthread_mutex_unlock(&v->lock);
}
int la_mac_gpu_video_submit(void *handle,void *pixel) {
    if(!handle || !pixel)return 0;
    CVPixelBufferRef buffer=pixel;
    OSType type=CVPixelBufferGetPixelFormatType(buffer);
    if(!CVPixelBufferGetIOSurface(buffer) ||
       (type!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
        type!=kCVPixelFormatType_420YpCbCr8BiPlanarFullRange && type!=kCVPixelFormatType_32BGRA))return 0;
    LAGpuViewer *v=(__bridge LAGpuViewer*)handle;
    pthread_mutex_lock(&v->lock);
    if(v->stopped || v->counters.failed){pthread_mutex_unlock(&v->lock);return 0;}
    v->counters.submitted++;
    if(v->pending){CVPixelBufferRelease(v->pending);v->counters.replaced++;v->diagnostics.mailbox_replaced++;}
    v->pending=CVPixelBufferRetain(buffer);v->pendingAt=hostUs();v->retry=NO;
    v->pendingSerial=++v->lastSerial;
    if(v->lastFrame)CVPixelBufferRelease(v->lastFrame);
    v->lastFrame=CVPixelBufferRetain(buffer);v->lastAt=v->pendingAt;
    [v wakeLocked];pthread_mutex_unlock(&v->lock);return 1;
}
void la_mac_gpu_video_stats(void *handle,LAGpuVideoStats *out) {
    *out=(LAGpuVideoStats){0};if(!handle)return;
    LAGpuViewer *v=(__bridge LAGpuViewer*)handle;
    pthread_mutex_lock(&v->lock);*out=v->counters;
    out->active=!v->stopped && !v->counters.failed;out->pending=v->pending!=NULL;out->in_flight=v->inflight;
    pthread_mutex_unlock(&v->lock);
}
/* Snapshot/reset only diagnostic interval data. Legacy stats and feedback
 * remain unchanged. Geometry values survive the snapshot, not a session reset. */
int la_mac_gpu_video_diagnostics(void *handle,LAGpuVideoDiagnostics *out,uint32_t capacity) {
    if(!out || capacity!=sizeof(*out))return 0;
    *out=(LAGpuVideoDiagnostics){0};if(!handle)return 0;
    LAGpuViewer *v=(__bridge LAGpuViewer*)handle;
    pthread_mutex_lock(&v->lock);
    uint64_t now=hostUs();v->diagnostics.elapsed_us=now-v->diagnosticStart;
    *out=v->diagnostics;
    memset(&v->diagnostics,0,offsetof(LAGpuVideoDiagnostics,view_x));v->diagnosticStart=now;
    pthread_mutex_unlock(&v->lock);return 1;
}
void la_mac_gpu_video_reset(void *handle) { if(handle)[(__bridge LAGpuViewer*)handle reset]; }
int la_mac_gpu_video_destroy(void *handle) {
    if(!handle)return 1;
    LAGpuViewer *v=(__bridge_transfer LAGpuViewer*)handle;
    [v reset];pthread_mutex_lock(&v->lock);v->stopped=YES;pthread_mutex_unlock(&v->lock);
    [v->view removeFromSuperview];
    return dispatch_group_wait(v->callbacks,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC))==0;
}
