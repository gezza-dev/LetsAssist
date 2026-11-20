/* ScreenCaptureKit implementation of IScreenCapture. Frames stay owned by the
 * stream through retained leases on the capture worker; AppKit points never become pixels. */
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CoreVideo/CoreVideo.h>
#import <pthread.h>
#import <AppKit/AppKit.h>
#include <stdint.h>
#include "letsassist_display.h"
#include "letsassist_indicator.h"
#include "letsassist_banner_input.h"
#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#import <CoreImage/CoreImage.h>
#include <fenv.h>
#include "letsassist_capture_surface.h"
#include <sys/time.h>
#include <mach/mach_time.h>
#include "letsassist_disk_access.h"
#include <string.h>

static uint64_t capture_ticks_us(uint64_t ticks) {
    static mach_timebase_info_data_t base;static dispatch_once_t once;
    dispatch_once(&once,^{mach_timebase_info(&base);});
    return (uint64_t)((long double)ticks*base.numer/base.denom/1000);
}
#if defined(LETSASSIST_CAPTURE_SURFACE_FIXTURE)
static uint64_t captureFixtureNowUs;
#endif
static uint64_t capture_now_us(void) {
#if defined(LETSASSIST_CAPTURE_SURFACE_FIXTURE)
    if(captureFixtureNowUs)return captureFixtureNowUs;
#endif
    return capture_ticks_us(mach_absolute_time());
}
static void capture_timing(LACaptureTiming *metric,uint64_t us) {
    static const uint64_t limits[]={8333,16667,25000,33333,50000,100000,250000};
    metric->count++;metric->total_us+=us;if(us>metric->max_us)metric->max_us=us;
    unsigned bin=0;while(bin<7 && us>limits[bin])bin++;metric->bins[bin]++;
}

static NSString *capture_error(NSError *error) {
    if(!error)return nil;
    NSString *text=[NSString stringWithFormat:@"%@ (domain=%@ code=%ld)",
        error.localizedDescription,error.domain,(long)error.code];
    NSError *underlying=error.userInfo[NSUnderlyingErrorKey];
    if(underlying)text=[text stringByAppendingFormat:@"; underlying %@ (domain=%@ code=%ld)",
        underlying.localizedDescription,underlying.domain,(long)underlying.code];
    return text;
}

@interface LACapture : NSObject <SCStreamOutput, SCStreamDelegate> {
@public
    pthread_mutex_t lock;
    CVPixelBufferRef latest;
    uint64_t generation, consumed;
    BOOL closed;
#if defined(LETSASSIST_CAPTURE_SURFACE_FIXTURE)
    BOOL fixturePermission;
#endif
    uint32_t sourceWidth,sourceHeight,targetWidth,targetHeight;
    uint64_t timestamp,completeFrames,idleFrames,replacedFrames,surfacesAcquired;
    LACaptureDiagnostics diagnostic;
    uint64_t diagnosticStart,captureId,lastCompleteArrival,lastPts,lastDisplay,
        lastAcquire,latestArrival;
    int64_t ptsEpoch;
    BOOL hasPts;
    uint32_t diagnosticFps,diagnosticQueueDepth;
    double lastScale,lastContentScale;
    LACaptureNotify notify;
    void *notifyContext;
    SCStreamConfiguration *configuration;
    NSString *failure;
    uint8_t *previous;
    size_t previousBytes;
}
@property(strong) SCStream *stream;
@property(strong) dispatch_queue_t queue;
@end
@implementation LACapture
- (id)init { if ((self=[super init])) {pthread_mutex_init(&lock,NULL);
    diagnosticStart=captureId=capture_now_us();} return self; }
- (void)dealloc { if(latest) CVPixelBufferRelease(latest);
    free(previous);
    pthread_mutex_destroy(&lock); }
- (void)stream:(SCStream *)s didStopWithError:(NSError *)e {
    (void)s; pthread_mutex_lock(&lock); failure=capture_error(e); pthread_mutex_unlock(&lock);
}
- (void)stream:(SCStream *)s didOutputSampleBuffer:(CMSampleBufferRef)b ofType:(SCStreamOutputType)t {
    (void)s;
    if(t!=SCStreamOutputTypeScreen)return;
    uint64_t arrived=capture_now_us();
    pthread_mutex_lock(&lock);
    if(closed){pthread_mutex_unlock(&lock);return;}
    diagnostic.callbacks++;
    if(!CMSampleBufferIsValid(b)) {diagnostic.invalid++;pthread_mutex_unlock(&lock);return;}
    NSArray *a=(__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b,false);
    if(!a.count){diagnostic.invalid++;pthread_mutex_unlock(&lock);return;}
    SCFrameStatus status=[a[0][SCStreamFrameInfoStatus] integerValue];
    if(status==SCFrameStatusIdle) {
        idleFrames++;diagnostic.idle++;pthread_mutex_unlock(&lock);return;
    }
    if(status!=SCFrameStatusComplete){diagnostic.other++;pthread_mutex_unlock(&lock);return;}
    diagnostic.complete++;
    if(lastCompleteArrival)capture_timing(&diagnostic.arrival_gap,arrived-lastCompleteArrival);
    lastCompleteArrival=arrived;
    CMTime pts=CMSampleBufferGetPresentationTimeStamp(b);
    uint64_t ptsUs=0,displayUs=0;
    if(CMTIME_IS_NUMERIC(pts) && pts.value>=0 && pts.timescale>0) {
        ptsUs=(uint64_t)((long double)pts.value*1000000/pts.timescale);
        if(hasPts) {
            if(pts.epoch==ptsEpoch && ptsUs>lastPts)capture_timing(&diagnostic.pts_gap,ptsUs-lastPts);
            else diagnostic.pts_nonmonotonic++;
        }
        lastPts=ptsUs;ptsEpoch=pts.epoch;hasPts=YES;
    } else {diagnostic.pts_invalid++;hasPts=NO;}
    NSNumber *display=a[0][SCStreamFrameInfoDisplayTime];
    if([display isKindOfClass:NSNumber.class] && display.unsignedLongLongValue) {
        displayUs=capture_ticks_us(display.unsignedLongLongValue);
        if(lastDisplay) {
            if(displayUs>lastDisplay)capture_timing(&diagnostic.display_gap,displayUs-lastDisplay);
            else diagnostic.display_nonmonotonic++;
        }
        if(arrived>=displayUs)capture_timing(&diagnostic.display_lag,arrived-displayUs);
        else diagnostic.display_invalid++; /* Do not underflow clocks/future timestamps. */
        lastDisplay=displayUs;
    } else {diagnostic.display_invalid++;lastDisplay=0;}
    lastScale=[a[0][SCStreamFrameInfoScaleFactor] doubleValue];
    lastContentScale=[a[0][SCStreamFrameInfoContentScale] doubleValue];
    CVPixelBufferRef p=CMSampleBufferGetImageBuffer(b);
    if(!p){diagnostic.no_image++;pthread_mutex_unlock(&lock);return;}
    if(!closed) {
        if((CVPixelBufferGetWidth(p)!=targetWidth ||
                           CVPixelBufferGetHeight(p)!=targetHeight)) {
            diagnostic.size_rejected++;pthread_mutex_unlock(&lock);return; /* Old size after a reconfiguration. */
        }
        completeFrames++;
        if(latest && generation!=consumed){replacedFrames++;diagnostic.replaced++;}
        latestArrival=arrived;
        struct timeval now;gettimeofday(&now,NULL);
        timestamp=(uint64_t)now.tv_sec*1000+now.tv_usec/1000;
        CVPixelBufferRetain(p); if(latest) CVPixelBufferRelease(latest); latest=p; generation++;
        if(notify){diagnostic.notifications++;notify(notifyContext);} /* Removal synchronizes on this lock. */
    }
    pthread_mutex_unlock(&lock);
}
@end
uint32_t la_capture_permission(int request) {
    BOOL granted=CGPreflightScreenCaptureAccess();
    if(request && !granted) {
        /* ScreenCaptureKit triggers the modern Screen & System Audio Recording
         * TCC dialog and registers the signed bundle in System Settings.
         * TCC's dialog owns its Settings action. Do not open the pane here. */
        dispatch_async(dispatch_get_main_queue(), ^{
            @autoreleasepool {
                NSBundle *bundle=NSBundle.mainBundle;
                NSLog(@"Screen Recording explicit request: bundle=%@ name=%@",
                    bundle.bundleIdentifier,
                    [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: bundle.bundleURL.lastPathComponent);
                [SCShareableContent getShareableContentExcludingDesktopWindows:NO
                                                             onScreenWindowsOnly:NO
                                                               completionHandler:^(SCShareableContent *content, NSError *error) {
                    NSLog(@"Screen Recording SCShareableContent request returned: bundle=%@ granted=%d error=%@",
                        bundle.bundleIdentifier, content!=nil, error.localizedDescription ?: @"none");
                }];
            }
        });
    }
    return granted;
}
static _Thread_local char last_disk_diagnostic[160];
/* FDA has no public preflight API. The per-user TCC path can disappear or
 * remain inaccessible on macOS 27 even with FDA. Check the system-protected
 * file first, retaining the user-file fallback for older systems/UNIX ACLs.
 * Neither file's contents are read. This remains an empirical access check;
 * actual file-transfer operations must still handle their own OS denials. */
int la_full_disk_permission(void) {
    @autoreleasepool {
        NSString *path=[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/com.apple.TCC/TCC.db"];
        LADiskAccessResult result=la_disk_access_check(
            "/Library/Application Support/com.apple.TCC/TCC.db",
            path.fileSystemRepresentation,la_disk_access_probe,NULL);
        char diagnostic[160];
        snprintf(diagnostic,sizeof(diagnostic),
            "Full Disk Access probe: state=%s system_errno=%d user_errno=%d (-1=not attempted)",
            result.state==1?"enabled":result.state==0?"disabled":"unknown",
            result.system_error,result.user_error);
        if (strcmp(last_disk_diagnostic,diagnostic)) {
            memcpy(last_disk_diagnostic,diagnostic,strlen(diagnostic)+1);
            NSLog(@"%s",diagnostic);
        }
        return result.state;
    }
}
int la_open_permission_settings(int permission) {
    @autoreleasepool {
        NSString *pane;
        switch(permission) {
            case 0:pane=@"Privacy_Accessibility";break;
            case 1:pane=@"Privacy_ScreenCapture";break;
            case 2:pane=@"Privacy_AllFiles";break;
            default:return 0;
        }
        NSString *destination;
        if (@available(macOS 13.0, *))
            destination=@"x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?";
        else destination=@"x-apple.systempreferences:com.apple.preference.security?";
        NSURL *url=[NSURL URLWithString:[destination stringByAppendingString:pane]];
        return [NSWorkspace.sharedWorkspace openURL:url];
    }
}
uint32_t la_capture_display(uint32_t index, uint32_t *w, uint32_t *h) {
    CGDirectDisplayID ids[32]; uint32_t count=0;
    if(CGGetActiveDisplayList(32,ids,&count)!=kCGErrorSuccess || index>=count) return 0;
    la_display_pixel_size(ids[index],w,h);return ids[index];
}
/* Origins remain Quartz points; enumeration and capture both use the display
 * mode's backing pixels, including Retina and scaled display modes. */
uint32_t la_capture_display_info(uint32_t index, int32_t *left, int32_t *top,
                                 uint32_t *w, uint32_t *h, int32_t *primary) {
    uint32_t display=la_capture_display(index,w,h);
    if(!display)return 0;
    CGRect bounds=CGDisplayBounds(display);
    *left=(int32_t)bounds.origin.x;*top=(int32_t)bounds.origin.y;
    *primary=CGDisplayIsMain(display)!=0;
    return display;
}
/* Exact window + process match: exclude only the indicator, never the user's
 * entire application or another process reusing a retired window number. */
/* Default capture bound: keep the validated 2560x1600 Retina path, and bound larger
 * desktops before readback. The capture service scales; Pascal never does. */
static void capture_default_size(uint32_t *width,uint32_t *height) {
    uint32_t longer=MAX(*width,*height),shorter=MIN(*width,*height);
    if(longer<=2560 && shorter<=1600)return;
    if((uint64_t)longer*1600 >= (uint64_t)shorter*2560) {
        *width=(uint32_t)((uint64_t)*width*2560/longer);
        *height=(uint32_t)((uint64_t)*height*2560/longer);
    } else {
        *width=(uint32_t)((uint64_t)*width*1600/shorter);
        *height=(uint32_t)((uint64_t)*height*1600/shorter);
    }
    *width=MAX(2,*width&~1u);*height=MAX(2,*height&~1u);
}
static NSArray<SCWindow *> *capture_excluded_windows(NSArray<SCWindow *> *windows,uint32_t excludedWindow) {
    NSMutableArray *result=[NSMutableArray new];
    if(excludedWindow)for(SCWindow *w in windows)
        if(w.windowID==excludedWindow && w.owningApplication.processID==getpid())[result addObject:w];
    /* Never substitute an arbitrary overlay for the requested primary badge. */
    if(result.count)for(SCWindow *w in windows)
        if(w.windowID!=excludedWindow && w.owningApplication.processID==getpid() &&
            [w.title isEqualToString:LA_SCREEN_BORDER_TITLE])[result addObject:w];
    return result;
}
static int capture_open(uint32_t display, uint32_t fps, int showsCursor,
    uint32_t excludedWindow, uint32_t maximumWidth,uint32_t maximumHeight,
    void **out, char *error, uint32_t capacity) {
    @autoreleasepool {
    *out=NULL;
    if(!CGPreflightScreenCaptureAccess()) { snprintf(error,capacity,"Screen Recording permission is required in macOS System Settings");return -1; }
    LACapture *c=[LACapture new];
    c.queue=dispatch_queue_create("org.letsassist.capture",DISPATCH_QUEUE_SERIAL);
    dispatch_semaphore_t ready=dispatch_semaphore_create(0);
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:excludedWindow==0 completionHandler:^(SCShareableContent *content,NSError *e) {
        pthread_mutex_lock(&c->lock);
        if(c->closed) { pthread_mutex_unlock(&c->lock); dispatch_semaphore_signal(ready);return; }
        SCDisplay *chosen=nil;for(SCDisplay *d in content.displays) if(d.displayID==display) chosen=d;
        if(e || !chosen) { c->failure=capture_error(e) ?: @"Capture display is unavailable";pthread_mutex_unlock(&c->lock);dispatch_semaphore_signal(ready);return; }
        SCStreamConfiguration *config=[SCStreamConfiguration new];
        uint32_t width,height;la_display_pixel_size(display,&width,&height);
        uint32_t sourceWidth=width,sourceHeight=height;capture_default_size(&width,&height);
        fprintf(stderr,"ScreenCaptureKit capture: %ux%u -> %ux%u native scaling; indicator window exclusion %u; no Pascal resize\n",sourceWidth,sourceHeight,width,height,excludedWindow);
        c->sourceWidth=sourceWidth;c->sourceHeight=sourceHeight;
        la_capture_target_size(&width,&height,maximumWidth,maximumHeight);
        c->targetWidth=width;c->targetHeight=height;
        config.width=width;config.height=height;
        config.colorSpaceName=kCGColorSpaceSRGB;
        {
            config.pixelFormat=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
            config.colorMatrix=kCGDisplayStreamYCbCrMatrix_ITU_R_601_4;
            fprintf(stderr,"ScreenCaptureKit surface: NV12 420v %ux%u -> %ux%u, SCK matrix BT.601, output sRGB; retained surfaces, no CPU readback\n",sourceWidth,sourceHeight,width,height);
        }
        c->configuration=config;
        config.minimumFrameInterval=CMTimeMake(1,MAX(1,fps));
        /* This is the ScreenCaptureKit surface pool, not a FIFO of video work.
         * Capture/latest-frame refresh, async submission and VideoToolbox can
         * retain distinct surfaces together. Three buffers exhaust the pool
         * with window exclusion enabled, stopping Complete-frame callbacks
         * until a recovery refresh releases a lease. Leave room for capture
         * to produce the next surface; application admission stays latest-only. */
        config.queueDepth=5;config.showsCursor=showsCursor!=0;
        c->diagnosticFps=MAX(1,fps);c->diagnosticQueueDepth=5;
        NSArray *excluded=capture_excluded_windows(content.windows,excludedWindow);
        if(excludedWindow && excluded.count==0) {
            fprintf(stderr,"ScreenCaptureKit warning: indicator window %u not yet in shareable list; continuing capture\n",excludedWindow);
        }
        SCContentFilter *filter=[[SCContentFilter alloc] initWithDisplay:chosen excludingWindows:excluded];
        c.stream=[[SCStream alloc] initWithFilter:filter configuration:config delegate:c];
        NSError *addError=nil;
        if(![c.stream addStreamOutput:c type:SCStreamOutputTypeScreen sampleHandlerQueue:c.queue error:&addError]) {
            c->failure=capture_error(addError);pthread_mutex_unlock(&c->lock);dispatch_semaphore_signal(ready);return;
        }
        [c.stream startCaptureWithCompletionHandler:^(NSError *startError) {
            pthread_mutex_lock(&c->lock);c->failure=capture_error(startError);
            BOOL stop=c->closed;pthread_mutex_unlock(&c->lock);
            if(stop) [c.stream stopCaptureWithCompletionHandler:nil];
            dispatch_semaphore_signal(ready);
        }];
        pthread_mutex_unlock(&c->lock);
    }];
    long timeout=dispatch_semaphore_wait(ready,dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC));
    pthread_mutex_lock(&c->lock);BOOL failed=timeout || c->failure!=nil;
    if(failed) { c->closed=YES;snprintf(error,capacity,"%s",timeout?"ScreenCaptureKit startup timed out":c->failure.UTF8String); }
    pthread_mutex_unlock(&c->lock);
    if(failed) { [c.stream stopCaptureWithCompletionHandler:nil];return -1; }
    *out=(__bridge_retained void *)c;return 0;
    }
}
int la_capture_open_excluding_window(uint32_t display,uint32_t fps,int showsCursor,
    uint32_t excludedWindow,void **out,char *error,uint32_t capacity) {
    return capture_open(display,fps,showsCursor,excludedWindow,8192,8192,out,error,capacity);
}
#include "letsassist_capture_surface.inc"
/* Retain the existing ABI for callers without a session overlay. */
int la_capture_open(uint32_t display,uint32_t fps,int showsCursor,void **out,char *error,uint32_t capacity) {
    return la_capture_open_excluding_window(display,fps,showsCursor,0,out,error,capacity);
}
void la_capture_close(void *handle) {
    if(!handle)return;
    @autoreleasepool {
    LACapture *c=(__bridge_transfer LACapture *)handle;
    pthread_mutex_lock(&c->lock);c->closed=YES;
    c->notify=NULL;c->notifyContext=NULL;
    fprintf(stderr,"ScreenCaptureKit final: surfaces=%llu complete=%llu idle=%llu replaced=%llu latest=%d\n",(unsigned long long)c->surfacesAcquired,(unsigned long long)c->completeFrames,(unsigned long long)c->idleFrames,(unsigned long long)c->replacedFrames,c->latest!=NULL);
    if(c->latest){CVPixelBufferRelease(c->latest);c->latest=NULL;}
    pthread_mutex_unlock(&c->lock);
    dispatch_semaphore_t done=dispatch_semaphore_create(0);
    [c.stream stopCaptureWithCompletionHandler:^(NSError *e) {
        (void)e;
        /* Monterey can write this out parameter even on successful removal. */
        NSError *removeError=nil;
        [c.stream removeStreamOutput:c type:SCStreamOutputTypeScreen error:&removeError];
        c.stream=nil;dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC));
    }
}
/* No fresh frame is 1. A too-small buffer returns 2 and required geometry;
 * the frame is only consumed after a successful copy. */
int la_capture_copy(void *handle,void *pixels,uint64_t bytes,uint32_t *w,uint32_t *h,uint32_t *stride,char *error,uint32_t capacity) {
    @autoreleasepool {
    LACapture *c=(__bridge LACapture *)handle;if(!c)return -1;
    pthread_mutex_lock(&c->lock);
    if(c->failure || !CGPreflightScreenCaptureAccess()) {
        snprintf(error,capacity,"%s",c->failure?c->failure.UTF8String:"Screen Recording permission was revoked");pthread_mutex_unlock(&c->lock);return -1;
    }
    if(!c->latest || c->generation==c->consumed) { pthread_mutex_unlock(&c->lock);return 1; }
    CVPixelBufferRef p=c->latest;*w=(uint32_t)CVPixelBufferGetWidth(p);*h=(uint32_t)CVPixelBufferGetHeight(p);*stride=*w*4;
    if(!pixels || bytes<(uint64_t)*stride**h) { pthread_mutex_unlock(&c->lock);return 2; }
    if(la_capture_surface_bgra(p,pixels,bytes,*stride,error,capacity)) {pthread_mutex_unlock(&c->lock);return -1;}
    c->consumed=c->generation;
    size_t size=(size_t)*stride**h;
    BOOL same=c->previousBytes==size && !memcmp(c->previous,pixels,size);
    if(!same) {
        if(c->previousBytes!=size) {
            uint8_t *next=realloc(c->previous,size);
            if(!next){snprintf(error,capacity,"Capture comparison allocation failed");pthread_mutex_unlock(&c->lock);return -1;}
            c->previous=next;c->previousBytes=size;
        }
        memcpy(c->previous,pixels,size);
    }
    pthread_mutex_unlock(&c->lock);return same?1:0;
    }
}

/* Authenticated input only: the shared session owns the enabled state. */
typedef struct { uint32_t display; int enabled; uint8_t keys[256]; uint32_t buttons; CGEventFlags flags; CGPoint point,clickPoint; double lastClick; uint32_t lastButton,clickCount; } LAInput;
int la_input_permission(int request) {
    NSDictionary *passive=@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@NO};
    BOOL granted=AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)passive);
    if(request && !granted) {
        /* Prompting must run on the main thread; TCC's dialog owns its Settings action. */
        dispatch_async(dispatch_get_main_queue(), ^{
            @autoreleasepool {
                NSBundle *bundle=NSBundle.mainBundle;
                NSLog(@"Accessibility explicit request: bundle=%@ name=%@",
                    bundle.bundleIdentifier,
                    [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: bundle.bundleURL.lastPathComponent);
                NSDictionary *prompt=@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES};
                BOOL result=AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)prompt);
                NSLog(@"Accessibility explicit request returned: bundle=%@ granted=%d",
                    bundle.bundleIdentifier,result);
            }
        });
    }
    return granted;
}
/* USB keyboard usages -> Apple virtual key positions. Unicode text travels
 * separately; this table only handles physical keys and shortcuts. */
int la_input_keycode(uint32_t u) {
    static const int letters[]={0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6};
    static const int digits[]={18,19,20,21,23,22,26,28,25,29};
    static const int functions[]={122,120,99,118,96,97,98,100,101,109,103,111};
    if(u>=4 && u<=29)return letters[u-4];if(u>=30 && u<=39)return digits[u-30];
    if(u>=58 && u<=69)return functions[u-58];
    switch(u) {
    case 40:return 36;case 41:return 53;case 42:return 51;case 43:return 48;case 44:return 49;
    case 45:return 27;case 46:return 24;case 47:return 33;case 48:return 30;case 49:return 42;
    case 51:return 41;case 52:return 39;case 53:return 50;case 54:return 43;case 55:return 47;case 56:return 44;
    case 57:return 57;case 73:return 114;case 74:return 115;case 75:return 116;case 76:return 117;case 77:return 119;case 78:return 121;
    case 79:return 124;case 80:return 123;case 81:return 125;case 82:return 126;
    case 84:return 75;case 85:return 67;case 86:return 78;case 87:return 69;case 88:return 76;
    case 89:return 83;case 90:return 84;case 91:return 85;case 92:return 86;case 93:return 87;case 94:return 88;
    case 95:return 89;case 96:return 91;case 97:return 92;case 98:return 82;case 99:return 65;
    case 224:return 59;case 225:return 56;case 226:return 58;case 227:return 55;
    case 228:return 62;case 229:return 60;case 230:return 61;case 231:return 54;default:return -1;
    }
}
static CGEventFlags input_flags(LAInput *s) {
    return ((s->keys[224]||s->keys[228])?kCGEventFlagMaskControl:0) |
      ((s->keys[225]||s->keys[229])?kCGEventFlagMaskShift:0) |
      ((s->keys[226]||s->keys[230])?kCGEventFlagMaskAlternate:0) |
      ((s->keys[227]||s->keys[231])?kCGEventFlagMaskCommand:0);
}
static void input_post_with_flags(CGEventRef e, CGEventFlags flags) { if(e) {
    CGEventSetFlags(e,flags);
    CGEventSetIntegerValueField(e,kCGEventSourceUserData,LA_REMOTE_INPUT_MARKER);
    CGEventPost(kCGHIDEventTap,e);CFRelease(e);
} }
static void input_post(LAInput *s,CGEventRef e) { input_post_with_flags(e,s->flags); }
static CGMouseButton input_button(uint32_t b) { return b==1?kCGMouseButtonLeft:b==2?kCGMouseButtonRight:(CGMouseButton)(b-1); }
static CGEventType input_button_type(uint32_t b,int down) {
    return b==1?(down?kCGEventLeftMouseDown:kCGEventLeftMouseUp):b==2?(down?kCGEventRightMouseDown:kCGEventRightMouseUp):(down?kCGEventOtherMouseDown:kCGEventOtherMouseUp);
}
void *la_input_open(uint32_t display) { LAInput *s=calloc(1,sizeof(*s));if(s)s->display=display;return s; }
void la_input_enable(void *handle,int enabled) {
    LAInput *s=handle;if(!s)return;
    if(!enabled) {
        for(int u=0;u<256;u++)if(s->keys[u]) { s->keys[u]=0;s->flags=input_flags(s);input_post(s,CGEventCreateKeyboardEvent(NULL,(CGKeyCode)la_input_keycode(u),false)); }
        for(uint32_t b=1;b<=5;b++)if(s->buttons&(1u<<b))input_post(s,CGEventCreateMouseEvent(NULL,input_button_type(b,0),s->point,input_button(b)));
        s->buttons=0;s->flags=0;
    }
    s->enabled=enabled;
}
static int input_display_is_attached(uint32_t display) {
    CGDirectDisplayID ids[32];uint32_t count=0;
    if(CGGetActiveDisplayList(32,ids,&count)!=kCGErrorSuccess)return 0;
    for(uint32_t i=0;i<count;i++)if(ids[i]==display)return 1;
    return 0;
}
int la_input_set_display(void *handle,uint32_t display) {
    LAInput *s=handle;
    if(!s || !input_display_is_attached(display))return -1;
    if(s->display==display)return 0;
    int enabled=s->enabled;
    la_input_enable(s,0); /* Release on the old display before retargeting. */
    s->display=display;s->enabled=enabled;
    s->lastClick=0;s->lastButton=0;s->clickCount=0;
    return 0;
}
void la_input_close(void *s) { la_input_enable(s,0);free(s); }
static CGPoint input_display_point(CGRect bounds,uint32_t x,uint32_t y) {
    return CGPointMake(bounds.origin.x+x*(bounds.size.width-1)/65535.,
                       bounds.origin.y+y*(bounds.size.height-1)/65535.);
}
int la_input_inject(void *handle,uint32_t kind,uint32_t action,uint32_t button,uint32_t x,uint32_t y,int32_t wheel,uint32_t page,uint32_t usage,uint32_t codepoint) {
    LAInput *s=handle;if(!s || !s->enabled)return 1;
    if(!input_display_is_attached(s->display)) { la_input_enable(s,0);return -2; }
    if(!la_input_permission(0)) { la_input_enable(s,0);return -1; }
    if(kind==1) {
        s->point=input_display_point(CGDisplayBounds(s->display),x,y);
        CGEventType t=kCGEventMouseMoved;CGMouseButton b=kCGMouseButtonLeft;
        if(s->buttons&(1u<<1))t=kCGEventLeftMouseDragged;
        else if(s->buttons&(1u<<2)){t=kCGEventRightMouseDragged;b=kCGMouseButtonRight;}
        else if(s->buttons&(1u<<3)){t=kCGEventOtherMouseDragged;b=kCGMouseButtonCenter;}
        input_post(s,CGEventCreateMouseEvent(NULL,t,s->point,b));
    } else if(kind==2 && button>=1 && button<=5 && (action==1 || action==2)) {
        if(action==2 && !(s->buttons&(1u<<button)))return 1;
        if(action==1)s->buttons|=1u<<button;else s->buttons&=~(1u<<button);
        if(action==1) {
            double now=CFAbsoluteTimeGetCurrent();
            double dx=s->point.x-s->clickPoint.x,dy=s->point.y-s->clickPoint.y;
            if(s->lastButton==button && now-s->lastClick<=[NSEvent doubleClickInterval] && dx*dx+dy*dy<=16)
                s->clickCount++;
            else s->clickCount=1;
            s->lastClick=now;s->lastButton=button;s->clickPoint=s->point;
        }
        CGEventRef e=CGEventCreateMouseEvent(NULL,input_button_type(button,action==1),s->point,input_button(button));
        if(e)CGEventSetIntegerValueField(e,kCGMouseEventClickState,s->clickCount);
        input_post(s,e);
    } else if(kind==3) input_post(s,CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitPixel,1,wheel));
    else if(kind==4 && page==7 && usage<256 && (action==1||action==2)) {
        int key=la_input_keycode(usage);if(key<0)return 1;s->keys[usage]=action==1;s->flags=input_flags(s);
        input_post(s,CGEventCreateKeyboardEvent(NULL,(CGKeyCode)key,action==1));
    } else if(kind==5 && codepoint<=0x10ffff && !(codepoint>=0xd800 && codepoint<=0xdfff)) {
        UniChar chars[2];UniCharCount count=1;
        if(codepoint>0xffff){uint32_t n=codepoint-0x10000;chars[0]=0xd800+(n>>10);chars[1]=0xdc00+(n&1023);count=2;}else chars[0]=(UniChar)codepoint;
        // The sender has already composed the character, including any AltGr
        // or Shift that may still be held by a Lazarus peer.
        for(int down=1;down>=0;down--) {
            CGEventRef e=CGEventCreateKeyboardEvent(NULL,0,down);
            if(e)CGEventKeyboardSetUnicodeString(e,count,chars);
            input_post_with_flags(e,0);
        }
    } else return 1;
    return 0;
}

#ifdef LETSASSIST_DISPLAY_TEST
#include <assert.h>
#include <math.h>
/* Monterey's removeStreamOutput can write through its NSError out argument,
 * even after successful stop. Exercise that callback on a foreign thread. */
@interface LAStopFixture : NSObject
@property BOOL removed;
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *))completion;
- (BOOL)removeStreamOutput:(id)output type:(SCStreamOutputType)type error:(NSError **)error;
@end
@implementation LAStopFixture
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT,0),^{ completion(nil); });
}
- (BOOL)removeStreamOutput:(id)output type:(SCStreamOutputType)type error:(NSError **)error {
    (void)output;(void)type;assert(error);*error=nil;self.removed=YES;return YES;
}
@end
@interface LAWindowFixture : NSObject
@property uint32_t windowID;
@property pid_t processID;
@property(copy) NSString *title;
- (id)owningApplication;
@end
@implementation LAWindowFixture
- (id)owningApplication { return self; }
@end
int main(void) {
    uint32_t width,height;
    width=5120;height=2880;capture_default_size(&width,&height);assert(width==2560 && height==1440);
    width=2880;height=5120;capture_default_size(&width,&height);assert(width==1440 && height==2560);
    width=2560;height=1600;capture_default_size(&width,&height);assert(width==2560 && height==1600);
    width=1920;height=1080;capture_default_size(&width,&height);assert(width==1920 && height==1080);
    width=3440;height=1440;capture_default_size(&width,&height);assert(width==2560 && height==1070);
    puts("PASS native capture bounds: 5K, portrait, Retina 2560x1600 unchanged, smaller display, ultrawide");
    /* Test pure coordinates; never post input or request permissions. */
    @autoreleasepool {
        for(int i=0;i<20;i++) {
            LACapture *capture=[LACapture new];LAStopFixture *stream=[LAStopFixture new];
            capture.stream=(SCStream *)stream;
            la_capture_close((__bridge_retained void *)capture);
            assert(stream.removed && capture.stream==nil);
        }
        puts("PASS 20 asynchronous capture stops: valid NSError output, completion and stream release");
        LAWindowFixture *badge=[LAWindowFixture new],*other=[LAWindowFixture new],*foreign=[LAWindowFixture new];
        badge.windowID=42;badge.processID=getpid();
        other.windowID=43;other.processID=getpid();
        foreign.windowID=42;foreign.processID=getpid()+1;
        NSArray *windows=@[other,foreign,badge];
        NSArray *selected=capture_excluded_windows(windows,42);
        assert(selected.count==1 && selected.firstObject==badge);
        assert(capture_excluded_windows(windows,0).count==0);
        assert(capture_excluded_windows(windows,44).count==0);
        LAWindowFixture *border=[LAWindowFixture new],*foreignBorder=[LAWindowFixture new];
        border.windowID=45;border.processID=getpid();border.title=LA_SCREEN_BORDER_TITLE;
        foreignBorder.windowID=46;foreignBorder.processID=getpid()+1;foreignBorder.title=LA_SCREEN_BORDER_TITLE;
        windows=@[border,foreignBorder,other,badge];
        selected=capture_excluded_windows(windows,42);
        assert(selected.count==2 && [selected containsObject:badge] && [selected containsObject:border]);
        assert(capture_excluded_windows(windows,44).count==0);
        puts("PASS capture exclusion: exact indicator window in this process only, no whole-app exclusion, missing/stale ID rejected");
    }
    for(uint32_t i=0;;i++) {
        uint32_t w=0,h=0;int32_t left=0,top=0,primary=0;
        uint32_t display=la_capture_display_info(i,&left,&top,&w,&h,&primary);
        if(!display)break;
        CGRect bounds=CGDisplayBounds(display);
        CGDisplayModeRef mode=CGDisplayCopyDisplayMode(display);assert(mode);
        assert(w==CGDisplayModeGetPixelWidth(mode) && h==CGDisplayModeGetPixelHeight(mode));
        CGDisplayModeRelease(mode);
        assert(left==(int32_t)bounds.origin.x && top==(int32_t)bounds.origin.y);
        assert(primary==(CGDisplayIsMain(display)!=0));
        assert(w>0 && h>0);
    }
    CGRect layouts[]={CGRectMake(0,0,2560,1440),CGRectMake(-1200,-300,1200,1920),
                      CGRectMake(2560,-400,1920,1080),CGRectMake(-1920,-1080,1920,1080)};
    for(unsigned i=0;i<sizeof(layouts)/sizeof(layouts[0]);i++) {
        CGRect r=layouts[i];CGPoint a=input_display_point(r,0,0),b=input_display_point(r,65535,65535);
        assert(a.x==r.origin.x && a.y==r.origin.y);
        assert(b.x==r.origin.x+r.size.width-1 && b.y==r.origin.y+r.size.height-1);
        CGPoint m=input_display_point(r,32768,32768);
        assert(fabs(m.x-(r.origin.x+(r.size.width-1)/2))<0.03);
        assert(fabs(m.y-(r.origin.y+(r.size.height-1)/2))<0.03);
    }
    LAInput *s=la_input_open(CGMainDisplayID());assert(s);
    assert(la_input_set_display(s,CGMainDisplayID())==0 && !s->enabled);
    uint32_t before=s->display;assert(la_input_set_display(s,UINT32_MAX)==-1 && s->display==before);
    s->display=UINT32_MAX;s->enabled=1;
    assert(la_input_inject(s,1,0,0,32768,32768,0,0,0,0)==-2 && !s->enabled);
    la_input_close(s);
    puts("PASS native display coordinates: Retina logical space, portrait/negative origins, corners, retarget gate and vanished-display rejection (no input posted)");
    return 0;
}
#endif
