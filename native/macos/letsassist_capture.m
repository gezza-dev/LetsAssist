/* ScreenCaptureKit implementation of IScreenCapture. Frames stay owned by the
 * stream until copied on the capture worker; AppKit points never become pixels. */
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CoreVideo/CoreVideo.h>
#import <pthread.h>
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>

@interface LACapture : NSObject <SCStreamOutput, SCStreamDelegate> {
@public
    pthread_mutex_t lock;
    CVPixelBufferRef latest;
    uint64_t generation, consumed;
    BOOL closed;
    NSString *failure;
}
@property(strong) SCStream *stream;
@property(strong) dispatch_queue_t queue;
@end
@implementation LACapture
- (id)init { if ((self=[super init])) pthread_mutex_init(&lock,NULL); return self; }
- (void)dealloc { if(latest) CVPixelBufferRelease(latest); pthread_mutex_destroy(&lock); }
- (void)stream:(SCStream *)s didStopWithError:(NSError *)e {
    (void)s; pthread_mutex_lock(&lock); failure=e.localizedDescription; pthread_mutex_unlock(&lock);
}
- (void)stream:(SCStream *)s didOutputSampleBuffer:(CMSampleBufferRef)b ofType:(SCStreamOutputType)t {
    (void)s;
    if(t!=SCStreamOutputTypeScreen || !CMSampleBufferIsValid(b)) return;
    NSArray *a=(__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b,false);
    if(!a.count || [a[0][SCStreamFrameInfoStatus] integerValue]!=SCFrameStatusComplete) return;
    CVPixelBufferRef p=CMSampleBufferGetImageBuffer(b); if(!p) return;
    pthread_mutex_lock(&lock);
    if(!closed) { CVPixelBufferRetain(p); if(latest) CVPixelBufferRelease(latest); latest=p; generation++; }
    pthread_mutex_unlock(&lock);
}
@end
uint32_t la_capture_permission(int request) {
    return CGPreflightScreenCaptureAccess() || (request && CGRequestScreenCaptureAccess());
}
/* FDA has no public preflight API. Probe only an owned protected file handle;
 * never read/query TCC data or change permissions. Absence/other OS errors are
 * unknown, not a grant. This empirical check must be reviewed for new macOS. */
int la_full_disk_permission(void) {
    @autoreleasepool {
        NSString *path=[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/com.apple.TCC/TCC.db"];
        int fd=open(path.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);
        if(fd>=0) { close(fd);return 1; }
        return errno==EPERM?0:-1;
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
        NSURL *url=[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:pane]];
        return [NSWorkspace.sharedWorkspace openURL:url];
    }
}
uint32_t la_capture_display(uint32_t index, uint32_t *w, uint32_t *h) {
    CGDirectDisplayID ids[32]; uint32_t count=0;
    if(CGGetActiveDisplayList(32,ids,&count)!=kCGErrorSuccess || index>=count) return 0;
    *w=(uint32_t)CGDisplayPixelsWide(ids[index]); *h=(uint32_t)CGDisplayPixelsHigh(ids[index]);return ids[index];
}
/* Keep the original enumeration ABI and capture resolution. Origins belong
 * to global Quartz coordinates; width/height match SCStreamConfiguration's
 * output pixels below. CGDisplayPixelsWide/High need not equal the panel's
 * Retina backing raster (for example, 2560x1440 output on a 5120x2880 panel).
 * Do not multiply these dimensions by the GUI's backingScaleFactor. */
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
static NSArray<SCWindow *> *capture_excluded_windows(NSArray<SCWindow *> *windows,uint32_t excludedWindow) {
    NSMutableArray *result=[NSMutableArray new];
    if(excludedWindow)for(SCWindow *w in windows)
        if(w.windowID==excludedWindow && w.owningApplication.processID==getpid())[result addObject:w];
    return result;
}
int la_capture_open_excluding_window(uint32_t display, uint32_t fps, int showsCursor,
    uint32_t excludedWindow, void **out, char *error, uint32_t capacity) {
    @autoreleasepool {
    *out=NULL;
    if(!CGPreflightScreenCaptureAccess()) { snprintf(error,capacity,"Screen Recording permission is required in macOS System Settings");return -1; }
    LACapture *c=[LACapture new]; c.queue=dispatch_queue_create("org.letsassist.capture",DISPATCH_QUEUE_SERIAL);
    dispatch_semaphore_t ready=dispatch_semaphore_create(0);
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:excludedWindow==0 completionHandler:^(SCShareableContent *content,NSError *e) {
        pthread_mutex_lock(&c->lock);
        if(c->closed) { pthread_mutex_unlock(&c->lock); dispatch_semaphore_signal(ready);return; }
        SCDisplay *chosen=nil;for(SCDisplay *d in content.displays) if(d.displayID==display) chosen=d;
        if(e || !chosen) { c->failure=e.localizedDescription ?: @"Capture display is unavailable";pthread_mutex_unlock(&c->lock);dispatch_semaphore_signal(ready);return; }
        SCStreamConfiguration *config=[SCStreamConfiguration new];
        config.width=CGDisplayPixelsWide(display);config.height=CGDisplayPixelsHigh(display);
        config.pixelFormat=kCVPixelFormatType_32BGRA;config.colorSpaceName=kCGColorSpaceSRGB;
        config.minimumFrameInterval=CMTimeMake(1,MAX(1,fps));config.queueDepth=3;config.showsCursor=showsCursor!=0;
        NSArray *excluded=capture_excluded_windows(content.windows,excludedWindow);
        if(excludedWindow && excluded.count!=1) {
            c->failure=@"Session indicator could not be excluded from capture";
            pthread_mutex_unlock(&c->lock);dispatch_semaphore_signal(ready);return;
        }
        SCContentFilter *filter=[[SCContentFilter alloc] initWithDisplay:chosen excludingWindows:excluded];
        c.stream=[[SCStream alloc] initWithFilter:filter configuration:config delegate:c];
        NSError *addError=nil;
        if(![c.stream addStreamOutput:c type:SCStreamOutputTypeScreen sampleHandlerQueue:c.queue error:&addError]) {
            c->failure=addError.localizedDescription;pthread_mutex_unlock(&c->lock);dispatch_semaphore_signal(ready);return;
        }
        [c.stream startCaptureWithCompletionHandler:^(NSError *startError) {
            pthread_mutex_lock(&c->lock);c->failure=startError.localizedDescription;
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
/* Retain the existing ABI for callers without a session overlay. */
int la_capture_open(uint32_t display,uint32_t fps,int showsCursor,void **out,char *error,uint32_t capacity) {
    return la_capture_open_excluding_window(display,fps,showsCursor,0,out,error,capacity);
}
void la_capture_close(void *handle) {
    if(!handle)return;
    @autoreleasepool {
    LACapture *c=(__bridge_transfer LACapture *)handle;
    pthread_mutex_lock(&c->lock);c->closed=YES;pthread_mutex_unlock(&c->lock);
    dispatch_semaphore_t done=dispatch_semaphore_create(0);
    [c.stream stopCaptureWithCompletionHandler:^(NSError *e) {
        (void)e;[c.stream removeStreamOutput:c type:SCStreamOutputTypeScreen error:NULL];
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
    CVReturn result=CVPixelBufferLockBaseAddress(p,kCVPixelBufferLock_ReadOnly);
    if(result!=kCVReturnSuccess) { snprintf(error,capacity,"Could not map captured frame (%d)",result);pthread_mutex_unlock(&c->lock);return -1; }
    const uint8_t *src=CVPixelBufferGetBaseAddress(p);size_t pitch=CVPixelBufferGetBytesPerRow(p);
    for(uint32_t y=0;y<*h;y++) memcpy((uint8_t *)pixels+y**stride,src+y*pitch,*stride);
    CVPixelBufferUnlockBaseAddress(p,kCVPixelBufferLock_ReadOnly);c->consumed=c->generation;
    pthread_mutex_unlock(&c->lock);return 0;
    }
}

/* Authenticated input only: the shared session owns the enabled state. */
typedef struct { uint32_t display; int enabled; uint8_t keys[256]; uint32_t buttons; CGEventFlags flags; CGPoint point,clickPoint; double lastClick; uint32_t lastButton,clickCount; } LAInput;
int la_input_permission(int request) {
    NSDictionary *options=@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@(request!=0)};
    return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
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
static void input_post(LAInput *s,CGEventRef e) { if(e) { CGEventSetFlags(e,s->flags);CGEventPost(kCGHIDEventTap,e);CFRelease(e); } }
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
        for(int down=1;down>=0;down--) {CGEventRef e=CGEventCreateKeyboardEvent(NULL,0,down);if(e)CGEventKeyboardSetUnicodeString(e,count,chars);input_post(s,e);}
    } else return 1;
    return 0;
}

#ifdef LETSASSIST_DISPLAY_TEST
#include <assert.h>
#include <math.h>
@interface LAWindowFixture : NSObject
@property uint32_t windowID;
@property pid_t processID;
- (id)owningApplication;
@end
@implementation LAWindowFixture
- (id)owningApplication { return self; }
@end
int main(void) {
    /* Test pure coordinates; never post input or request permissions. */
    @autoreleasepool {
        LAWindowFixture *badge=[LAWindowFixture new],*other=[LAWindowFixture new],*foreign=[LAWindowFixture new];
        badge.windowID=42;badge.processID=getpid();
        other.windowID=43;other.processID=getpid();
        foreign.windowID=42;foreign.processID=getpid()+1;
        NSArray *windows=@[other,foreign,badge];
        NSArray *selected=capture_excluded_windows(windows,42);
        assert(selected.count==1 && selected.firstObject==badge);
        assert(capture_excluded_windows(windows,0).count==0);
        assert(capture_excluded_windows(windows,44).count==0);
        puts("PASS capture exclusion: exact indicator window in this process only, no whole-app exclusion, missing/stale ID rejected");
    }
    for(uint32_t i=0;;i++) {
        uint32_t w=0,h=0;int32_t left=0,top=0,primary=0;
        uint32_t display=la_capture_display_info(i,&left,&top,&w,&h,&primary);
        if(!display)break;
        CGRect bounds=CGDisplayBounds(display);
        assert(w==CGDisplayPixelsWide(display) && h==CGDisplayPixelsHigh(display));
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
