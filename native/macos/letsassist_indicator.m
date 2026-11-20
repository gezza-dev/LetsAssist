/* Native equivalent of the Windows no-activate session badge with local control revocation.
 * Text and logical padding/opacity are supplied by the shared Pascal code. */
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#include <stdint.h>
#include <math.h>
#include <stdatomic.h>
#include <time.h>
#include "letsassist_indicator.h"
#include "letsassist_banner_input.h"

int la_indicator_show(void *handle,const char *text);

@interface LAIndicatorPanel : NSPanel
@end
@implementation LAIndicatorPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end
typedef void (*LAIndicatorClick)(void *context);

static NSColor *indicator_background(void) {
    return [NSColor colorWithSRGBRed:255/255. green:244/255. blue:194/255. alpha:1];
}

@interface LAIndicatorView : NSView
@property(copy) NSString *text;
@property(strong) NSDictionary *attributes;
@property CGFloat paddingX,paddingY;
@property LAIndicatorClick click;
@property void *clickContext;
@property BOOL clickEnabled;
@property(strong) NSColor *bannerColor;
@end
@implementation LAIndicatorView
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    if(self.bannerColor) {
        [self.bannerColor setFill];NSRectFillUsingOperation(self.bounds,NSCompositingOperationCopy);
    } else {
        [indicator_background() setFill];NSRectFill(self.bounds);
        [NSColor.blackColor setFill];NSFrameRectWithWidth(self.bounds,1);
    }
    [self.text drawInRect:NSInsetRect(self.bounds,self.paddingX,self.paddingY)
          withAttributes:self.attributes];
}
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:NSCursor.arrowCursor];
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event;return YES; }
- (void)mouseUp:(NSEvent *)event {
    (void)event; /* Pointer actions are accepted only by the local input tap. */
}
- (BOOL)accessibilityPerformPress {
    if (!self.clickEnabled || !self.window.visible || !self.click) return NO;
    self.click(self.clickContext);return YES;
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return self.text; }
- (NSString *)accessibilityRole { return self.clickEnabled ? NSAccessibilityButtonRole : NSAccessibilityStaticTextRole; }
@end
@interface LABorderView : NSView
@property BOOL suspended;
@end
@implementation LABorderView
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    [NSColor.clearColor setFill];NSRectFillUsingOperation(self.bounds,NSCompositingOperationCopy);
    [(self.suspended ? [NSColor colorWithSRGBRed:0 green:180/255. blue:0 alpha:1] :
        [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1]) setFill];
    /* NSFrameRectWithWidth uses the fill color, not the stroke color. */
    NSFrameRectWithWidth(self.bounds,3);
}
@end
@class LAIndicator;
@interface LAIndicatorMouseTap : NSObject
@property(strong) NSCondition *condition;
@property(strong) NSThread *thread;
@property(weak) LAIndicator *owner;
@property CGRect bounds;
@property BOOL enabled,ready,finished,stopping;
@property BOOL escapeEnabled;
@property BOOL observesClicks;
@property BOOL observesEscape;
@property int pressed;
@property uint64_t generation;
@property CFMachPortRef port;
@property CFRunLoopRef loop;
- (BOOL)start;
- (void)stop;
- (BOOL)filter:(CGEventRef)event down:(BOOL)down;
@end
@interface LAIndicator : NSObject
@property(strong) LAIndicatorPanel *panel;
@property(strong) LAIndicatorView *view;
@property CGFloat margin;
@property(strong) LAIndicatorPanel *border;
@property(strong) LABorderView *borderView;
@property uint32_t display;
@property(strong) LAIndicatorMouseTap *input;
@property uint64_t clickGeneration;
@property NSTimeInterval nextInputAttempt;
@property(strong) id screenObserver;
@property BOOL wantsVisible;
@property LAIndicatorClick escape;
@end
@implementation LAIndicator
@end
/* Quartz's time-since-last-event includes pointer repositioning during a
 * display mode switch. Track actual local pointer deltas at the session tap. */
static atomic_uint_fast64_t lastLocalMotion;
static atomic_bool monitorLocalMotion;

static BOOL is_local_pointer_motion(int64_t marker,int64_t pid,int64_t dx,int64_t dy) {
    return marker!=LA_REMOTE_INPUT_MARKER && pid==0 && (dx!=0 || dy!=0);
}

static BOOL is_local_escape(int64_t marker,int64_t pid,int64_t key,int64_t repeat) {
    return marker!=LA_REMOTE_INPUT_MARKER && pid==0 && key==53 && repeat==0;
}

/* -1 means the banner input tap is unavailable, so the caller can use its
 * existing fallback. 1 means real local motion within the priority interval. */
int la_indicator_local_pointer_recent(void) {
    if(!atomic_load(&monitorLocalMotion))return -1;
    uint64_t last=atomic_load(&lastLocalMotion);
    return last!=0 && clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-last<500000000;
}

static CGEventRef indicator_mouse_tap(CGEventTapProxy proxy,CGEventType type,
                                     CGEventRef event,void *context) {
    (void)proxy;
    LAIndicatorMouseTap *input=(__bridge LAIndicatorMouseTap *)context;
    if(type==kCGEventTapDisabledByTimeout || type==kCGEventTapDisabledByUserInput) {
        [input.condition lock];input.pressed=0;[input.condition unlock];
        CGEventTapEnable(input.port,true);return event;
    }
    if(type==kCGEventKeyDown) {
        if(!event || !is_local_escape(CGEventGetIntegerValueField(event,kCGEventSourceUserData),
            CGEventGetIntegerValueField(event,kCGEventSourceUnixProcessID),
            CGEventGetIntegerValueField(event,kCGKeyboardEventKeycode),
            CGEventGetIntegerValueField(event,kCGKeyboardEventAutorepeat))) return event;
        [input.condition lock];
        BOOL enabled=input.escapeEnabled && !input.stopping;
        uint64_t generation=input.generation;
        [input.condition unlock];
        if(enabled) {
            __weak LAIndicator *owner=input.owner;
            dispatch_async(dispatch_get_main_queue(), ^{
                LAIndicator *s=owner;
                if(s && s.clickGeneration==generation && s.escape)s.escape(NULL);
            });
        }
        return event;
    }
    if(type==kCGEventMouseMoved || type==kCGEventLeftMouseDragged ||
       type==kCGEventRightMouseDragged || type==kCGEventOtherMouseDragged) {
        if(event && is_local_pointer_motion(
            CGEventGetIntegerValueField(event,kCGEventSourceUserData),
            CGEventGetIntegerValueField(event,kCGEventSourceUnixProcessID),
            CGEventGetIntegerValueField(event,kCGMouseEventDeltaX),
            CGEventGetIntegerValueField(event,kCGMouseEventDeltaY)))
            atomic_store(&lastLocalMotion,clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
        return event;
    }
    if(type!=kCGEventLeftMouseDown && type!=kCGEventLeftMouseUp)return event;
    return [input filter:event down:type==kCGEventLeftMouseDown] ? NULL : event;
}
@implementation LAIndicatorMouseTap
- (instancetype)init {
    if((self=[super init]))self.condition=[NSCondition new];return self;
}
- (BOOL)start {
    self.thread=[[NSThread alloc] initWithTarget:self selector:@selector(run) object:nil];
    self.thread.name=@"LetsAssist local banner input";
    [self.condition lock];[self.thread start];
    while(!self.ready)[self.condition wait];
    BOOL available=self.port!=NULL;[self.condition unlock];return available;
}
- (void)run {
    @autoreleasepool {
        CGEventMask mask=CGEventMaskBit(kCGEventMouseMoved)|CGEventMaskBit(kCGEventLeftMouseDragged)|
          CGEventMaskBit(kCGEventRightMouseDragged)|CGEventMaskBit(kCGEventOtherMouseDragged);
        if(self.observesClicks)mask|=CGEventMaskBit(kCGEventLeftMouseDown)|CGEventMaskBit(kCGEventLeftMouseUp);
        BOOL keyboardAvailable=YES;
        if(self.observesEscape) {
            // A combined tap may be created with unauthorized event types omitted.
            // Verify the keyboard subscription before showing the Escape prompt.
            CGEventMask keys=CGEventMaskBit(kCGEventKeyDown);
            CFMachPortRef probe=CGEventTapCreate(kCGSessionEventTap,kCGHeadInsertEventTap,
              kCGEventTapOptionListenOnly,keys,indicator_mouse_tap,(__bridge void *)self);
            keyboardAvailable=probe!=NULL;
            if(probe) { CFMachPortInvalidate(probe);CFRelease(probe); }
            mask|=keys;
        }
        CGEventTapOptions options=self.observesClicks?kCGEventTapOptionDefault:kCGEventTapOptionListenOnly;
        CFMachPortRef port=keyboardAvailable ? CGEventTapCreate(kCGSessionEventTap,kCGHeadInsertEventTap,
          options,mask,indicator_mouse_tap,(__bridge void *)self) : NULL;
        CFRunLoopSourceRef source=port ? CFMachPortCreateRunLoopSource(NULL,port,0) : NULL;
        [self.condition lock];
        self.port=source ? port : NULL;self.loop=source ? CFRunLoopGetCurrent() : NULL;
        if(source) {
            CFRunLoopAddSource(self.loop,source,kCFRunLoopCommonModes);
            atomic_store(&lastLocalMotion,0);
            atomic_store(&monitorLocalMotion,true);
        }
        self.ready=YES;[self.condition broadcast];[self.condition unlock];
        if(source) { CGEventTapEnable(port,true);CFRunLoopRun(); }
        if(source) {
            atomic_store(&monitorLocalMotion,false);
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(),source,kCFRunLoopCommonModes);CFRelease(source);
        }
        [self.condition lock];
        self.loop=NULL;self.port=NULL;
        if(port) { CFMachPortInvalidate(port);CFRelease(port); }
        self.finished=YES;[self.condition broadcast];[self.condition unlock];
    }
}
- (void)stop {
    [self.condition lock];self.stopping=YES;self.enabled=NO;
    if(self.loop) {
        CFRunLoopRef loop=self.loop;
        CFRunLoopPerformBlock(loop,kCFRunLoopCommonModes,^{CFRunLoopStop(loop);});
        CFRunLoopWakeUp(loop);
    }
    while(self.thread && !self.finished)[self.condition wait];
    [self.condition unlock];self.thread=nil;
}
- (BOOL)filter:(CGEventRef)event down:(BOOL)down {
    if(!event)return NO;
    CGPoint point=CGEventGetLocation(event);int toggle=0;
    BOOL remote=CGEventGetIntegerValueField(event,kCGEventSourceUserData)==LA_REMOTE_INPUT_MARKER;
    [self.condition lock];
    int pressed=self.pressed;
    BOOL consumed=la_banner_filter(&pressed,down,CGRectContainsPoint(self.bounds,point),
      self.enabled && !self.stopping,remote,&toggle);
    self.pressed=pressed;
    uint64_t generation=self.generation;
    [self.condition unlock];
    if(toggle) {
        __weak LAIndicator *owner=self.owner;
        dispatch_async(dispatch_get_main_queue(),^{
            LAIndicator *s=owner;
            if(s && s.clickGeneration==generation)[s.view accessibilityPerformPress];
        });
    }
    return consumed;
}
@end
static void indicator_stop_input(LAIndicator *s) {
    ++s.clickGeneration;
    s.nextInputAttempt=0;
    [s.input stop];s.input=nil;
}
static NSRect indicator_frame(NSRect work,NSSize size,CGFloat margin) {
    return NSMakeRect(NSMinX(work)+floor((work.size.width-size.width)/2),
                      NSMaxY(work)-margin-size.height,size.width,size.height);
}
void *la_indicator_open(uint32_t paddingX,uint32_t paddingY,uint32_t margin,uint32_t alpha) {
    if(!NSThread.isMainThread || !NSApp)return NULL;
    @autoreleasepool {
        LAIndicator *s=[LAIndicator new];s.margin=margin;
        s.panel=[[LAIndicatorPanel alloc] initWithContentRect:NSMakeRect(0,0,1,1)
          styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
          backing:NSBackingStoreBuffered defer:NO];
        if(!s.panel)return NULL;
        s.panel.releasedWhenClosed=NO;s.panel.hidesOnDeactivate=NO;s.panel.canHide=NO;
        s.panel.level=NSFloatingWindowLevel;s.panel.ignoresMouseEvents=YES;
        s.panel.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|
          NSWindowCollectionBehaviorFullScreenAuxiliary|NSWindowCollectionBehaviorIgnoresCycle;
        s.panel.excludedFromWindowsMenu=YES;s.panel.hasShadow=NO;
        s.panel.backgroundColor=indicator_background();s.panel.alphaValue=MIN(alpha,255)/255.;
        s.panel.animationBehavior=NSWindowAnimationBehaviorNone;
        /* Explicit SCContentFilter exclusion is used, not sharingType=None. */
        s.view=[[LAIndicatorView alloc] initWithFrame:NSMakeRect(0,0,1,1)];
        s.view.paddingX=paddingX;s.view.paddingY=paddingY;
        NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];
        paragraph.alignment=NSTextAlignmentCenter;paragraph.lineBreakMode=NSLineBreakByWordWrapping;
        s.view.attributes=@{NSFontAttributeName:[NSFont systemFontOfSize:12],
          NSForegroundColorAttributeName:NSColor.blackColor,NSParagraphStyleAttributeName:paragraph};
        s.panel.contentView=s.view;
        s.display=CGMainDisplayID();
        s.border=[[LAIndicatorPanel alloc] initWithContentRect:NSMakeRect(0,0,1,1)
          styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
          backing:NSBackingStoreBuffered defer:NO];
        s.border.releasedWhenClosed=NO;s.border.hidesOnDeactivate=NO;s.border.canHide=NO;
        /* Keep the passive perimeter above the menu bar and Dock, while
           leaving menus/popups and all pointer interaction to macOS. */
        s.border.level=NSStatusWindowLevel;s.border.ignoresMouseEvents=YES;
        s.border.collectionBehavior=s.panel.collectionBehavior;
        s.border.excludedFromWindowsMenu=YES;s.border.hasShadow=NO;
        s.border.backgroundColor=NSColor.clearColor;s.border.opaque=NO;
        s.border.animationBehavior=NSWindowAnimationBehaviorNone;
        s.border.title=LA_SCREEN_BORDER_TITLE;
        s.borderView=[[LABorderView alloc] initWithFrame:NSMakeRect(0,0,1,1)];
        s.border.contentView=s.borderView;
        __weak LAIndicator *weakIndicator=s;
        s.screenObserver=[NSNotificationCenter.defaultCenter
            addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                LAIndicator *indicator=weakIndicator;
                if(indicator.wantsVisible && indicator.view.text)
                    la_indicator_show((__bridge void *)indicator,indicator.view.text.UTF8String);
            }];
        return (__bridge_retained void *)s;
    }
}
uint32_t la_indicator_window(void *handle) {
    return handle?(uint32_t)((__bridge LAIndicator *)handle).panel.windowNumber:0;
}
int la_indicator_visible(void *handle) {
    return handle && ((__bridge LAIndicator *)handle).panel.visible;
}
void la_indicator_set_border(void *handle,uint32_t display,int suspended) {
    if(!handle || !NSThread.isMainThread)return;
    LAIndicator *s=(__bridge LAIndicator *)handle;
    s.display=display ?: CGMainDisplayID();
    if(s.borderView.suspended!=(suspended!=0)) {
        s.borderView.suspended=suspended!=0;s.borderView.needsDisplay=YES;
    }
}
void la_indicator_set_click(void *handle,LAIndicatorClick callback,void *context,int enabled) {
    if (!handle || !NSThread.isMainThread) return;
    LAIndicator *s=(__bridge LAIndicator *)handle;
    s.view.click=callback;s.view.clickContext=context;
    s.view.clickEnabled=enabled && callback;
    s.panel.ignoresMouseEvents=YES;
    if(!s.view.clickEnabled && !s.escape && s.input)indicator_stop_input(s);
}
void la_indicator_set_escape(void *handle,LAIndicatorClick callback,uint8_t background,uint8_t opacity,uint8_t ink,uint8_t inkOpacity) {
    if(!handle || !NSThread.isMainThread)return;
    LAIndicator *s=(__bridge LAIndicator *)handle;
    s.escape=callback;
    s.panel.opaque=NO;s.panel.backgroundColor=NSColor.clearColor;s.panel.alphaValue=1;
    s.view.bannerColor=[NSColor colorWithSRGBRed:background/255. green:background/255. blue:background/255. alpha:opacity/255.];
    NSMutableDictionary *attributes=[s.view.attributes mutableCopy];
    attributes[NSFontAttributeName]=[NSFont boldSystemFontOfSize:13];
    attributes[NSForegroundColorAttributeName]=[NSColor colorWithSRGBRed:ink/255. green:ink/255. blue:ink/255. alpha:inkOpacity/255.];
    s.view.attributes=attributes;
    s.view.needsDisplay=YES;
}
int la_indicator_show(void *handle,const char *text) {
    if(!handle || !NSThread.isMainThread)return -1;
    @autoreleasepool {
        LAIndicator *s=(__bridge LAIndicator *)handle;NSScreen *screen=nil;
        s.wantsVisible=YES;
        for(NSScreen *candidate in NSScreen.screens)
            if([candidate.deviceDescription[@"NSScreenNumber"] unsignedIntValue]==s.display)screen=candidate;
        if(!screen) { indicator_stop_input(s);[s.panel orderOut:nil];[s.border orderOut:nil];return 0; }
        NSString *caption=[NSString stringWithUTF8String:text];if(!caption)return -1;
        NSRect work=screen.visibleFrame;
        CGFloat maxWidth=work.size.width-2*s.view.paddingX;
        if(maxWidth<=0)return -1;
        NSRect measure=[caption boundingRectWithSize:NSMakeSize(maxWidth,CGFLOAT_MAX)
          options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading
          attributes:s.view.attributes];
        NSSize size=NSMakeSize(MIN(work.size.width,ceil(measure.size.width)+2*s.view.paddingX),
          ceil(measure.size.height)+2*s.view.paddingY);
        NSRect frame=indicator_frame(work,size,s.margin);
        BOOL changed=![s.view.text isEqualToString:caption];
        if(changed) { s.view.text=caption;s.panel.title=caption; }
        if(!NSEqualRects(s.panel.frame,frame)) { [s.panel setFrame:frame display:YES];changed=YES; }
        if(changed)s.view.needsDisplay=YES;
        if(!NSEqualRects(s.border.frame,screen.frame))[s.border setFrame:screen.frame display:YES];
        if(!s.border.visible)[s.border orderFrontRegardless];
        [s.border displayIfNeeded];
        if(s.view.clickEnabled || s.escape) {
            if(!s.input) {
                NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
                if(now<s.nextInputAttempt)return -2;
                LAIndicatorMouseTap *input=[LAIndicatorMouseTap new];input.owner=s;
                input.observesClicks=s.view.clickEnabled;input.observesEscape=s.escape!=NULL;
                if(![input start]) { [input stop];s.nextInputAttempt=now+5;return -2; }
                s.input=input;s.nextInputAttempt=0;
            }
            /* Quartz uses the primary display's top-left origin; AppKit uses
               its bottom-left origin, including on secondary displays. */
            [s.input.condition lock];
            s.input.bounds=CGRectMake(NSMinX(frame),CGDisplayBounds(CGMainDisplayID()).size.height-
              NSMaxY(frame),frame.size.width,frame.size.height);
            s.input.enabled=s.view.clickEnabled;s.input.escapeEnabled=s.escape!=NULL;s.input.generation=s.clickGeneration;
            [s.input.condition unlock];
        }
        if(!s.panel.visible)[s.panel orderFrontRegardless];
        if(changed)[s.panel displayIfNeeded];
        return 0;
    }
}
void la_indicator_hide(void *handle) {
    if(handle && NSThread.isMainThread) {
        LAIndicator *s=(__bridge LAIndicator *)handle;
        s.wantsVisible=NO;
        indicator_stop_input(s);
        if(s.panel.visible)[s.panel orderOut:nil];
        if(s.border.visible)[s.border orderOut:nil];
    }
}
void la_indicator_close(void *handle) {
    if(!handle)return;
    @autoreleasepool {
        LAIndicator *s=(__bridge_transfer LAIndicator *)handle;
        s.wantsVisible=NO;
        if(s.screenObserver) {
            [NSNotificationCenter.defaultCenter removeObserver:s.screenObserver];
            s.screenObserver=nil;
        }
        indicator_stop_input(s);
        s.view.click=NULL;s.view.clickContext=NULL;s.view.clickEnabled=NO;
        [s.panel orderOut:nil];[s.panel close];
        [s.border orderOut:nil];[s.border close];
    }
}

#ifdef LETSASSIST_INDICATOR_TEST
#include <assert.h>
#include <stdio.h>
static void test_click(void *context) { ++*(unsigned *)context; }
static void test_drain_main_queue(void) {
    /* The callback is asynchronous. A fixed 50 ms run is not a completion
       barrier, particularly under Rosetta; preserve FIFO with a sentinel. */
    __block BOOL drained=NO;
    dispatch_async(dispatch_get_main_queue(),^{drained=YES;});
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:2];
    while(!drained && deadline.timeIntervalSinceNow>0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
          beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(drained);
}
static void test_border_pixels(LABorderView *view,BOOL suspended) {
    NSBitmapImageRep *image=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    assert(image && image.pixelsWide>16 && image.pixelsHigh>16);
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:image];
    CGFloat scaleX=image.pixelsWide/view.bounds.size.width;
    CGFloat scaleY=image.pixelsHigh/view.bounds.size.height;
    NSInteger x=(NSInteger)scaleX,y=(NSInteger)scaleY;
    NSInteger points[][2]={{x,image.pixelsHigh/2},{image.pixelsWide-1-x,image.pixelsHigh/2},
      {image.pixelsWide/2,y},{image.pixelsWide/2,image.pixelsHigh-1-y}};
    for(unsigned i=0;i<4;i++) {
        NSColor *color=[[image colorAtX:points[i][0] y:points[i][1]]
          colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(fabs(color.alphaComponent-1)<0.001);
        /* AppKit caches in the display's color profile; verify the visible
           hue rather than assuming byte-identical sRGB on every monitor. */
        if(suspended) {
            assert(color.greenComponent>color.redComponent+0.25);
            assert(color.greenComponent>color.blueComponent+0.25);
        } else {
            assert(color.redComponent>color.greenComponent+0.4);
            assert(color.redComponent>color.blueComponent+0.4);
        }
    }
    /* Only the three-point perimeter may be painted: the desktop stays clear. */
    assert([image colorAtX:(NSInteger)(4*scaleX) y:image.pixelsHigh/2].alphaComponent<0.001);
    assert([image colorAtX:image.pixelsWide/2 y:image.pixelsHigh/2].alphaComponent<0.001);
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        void *handle=la_indicator_open(12,5,8,230);assert(handle);
        LAIndicator *s=(__bridge LAIndicator *)handle;
        NSColor *background=[s.panel.backgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(fabs(background.redComponent-1)<0.001);
        assert(fabs(background.greenComponent-244/255.)<0.001);
        assert(fabs(background.blueComponent-194/255.)<0.001);
        NSWindow *key=NSApp.keyWindow,*main=NSApp.mainWindow;
        uint32_t number=la_indicator_window(handle);assert(number>0 && number<INT32_MAX);
        assert(s.border.windowNumber>0 && s.border.windowNumber!=number);
        assert(s.border.ignoresMouseEvents && !s.border.opaque && !s.border.hasShadow);
        assert(s.border.level>NSMainMenuWindowLevel && s.border.level<NSPopUpMenuWindowLevel);
        assert([s.border.title isEqualToString:LA_SCREEN_BORDER_TITLE]);
        assert(!la_indicator_visible(handle));
        unsigned clicks=0;
        const char *texts[]={"LetsAssist session active","LetsAssist remote control active"};
        for(unsigned i=0;i<6;i++) {
            assert(la_indicator_show(handle,texts[i%2])==0);
            assert(la_indicator_visible(handle) && la_indicator_window(handle)==number);
            assert(s.border.visible && !s.border.canBecomeKeyWindow);
            assert(NSEqualRects(s.border.frame,NSScreen.mainScreen.frame));
            assert(NSApp.keyWindow==key && NSApp.mainWindow==main);
            assert(!s.panel.canBecomeKeyWindow && !s.panel.canBecomeMainWindow);
            assert(s.panel.ignoresMouseEvents && !s.panel.hidesOnDeactivate && !s.panel.canHide);
            assert(fabs(s.panel.alphaValue-230/255.)<0.001);
            assert(s.view.text.length>0 && !s.panel.hasShadow);
            assert(s.panel.frame.size.height>s.view.paddingY*2);
            assert((s.panel.collectionBehavior&NSWindowCollectionBehaviorFullScreenAuxiliary)!=0);
            la_indicator_hide(handle);assert(!la_indicator_visible(handle));
            assert(!s.border.visible);
        }
        assert(is_local_pointer_motion(0,0,2,-1));
        assert(!is_local_pointer_motion(LA_REMOTE_INPUT_MARKER,0,2,-1));
        assert(!is_local_pointer_motion(0,0,0,0));
        assert(!is_local_pointer_motion(0,42,2,-1));
        assert(is_local_escape(0,0,53,0));
        assert(!is_local_escape(LA_REMOTE_INPUT_MARKER,0,53,0));
        assert(!is_local_escape(0,42,53,0));
        assert(!is_local_escape(0,0,53,1));
        assert(!is_local_escape(0,0,36,0));
        NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
        [center postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
        assert(!s.panel.visible && !s.border.visible);
        la_indicator_show(handle,texts[0]);
        NSRect displayFrame=NSScreen.mainScreen.frame;
        [s.border setFrame:NSInsetRect(displayFrame,40,40) display:NO];
        [s.panel setFrameOrigin:NSMakePoint(NSMinX(displayFrame),NSMinY(displayFrame))];
        [center postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
        assert(NSEqualRects(s.border.frame,displayFrame));
        assert(fabs(NSMidX(s.panel.frame)-NSMidX(NSScreen.mainScreen.visibleFrame))<=0.5);

        la_indicator_show(handle,"LetsAssist remote control active. Click here to immediately stop remote support");
        la_indicator_set_click(handle,test_click,&clicks,1);
        assert(s.panel.ignoresMouseEvents && [s.view acceptsFirstMouse:nil]);
        assert([s.view accessibilityPerformPress] && clicks==1);
        NSEvent *event=[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp
          location:NSMakePoint(10,10) modifierFlags:0 timestamp:0
          windowNumber:s.panel.windowNumber context:nil eventNumber:1 clickCount:1 pressure:0];
        [s.view mouseUp:event];assert(clicks==1);
        LAIndicatorMouseTap *filter=[LAIndicatorMouseTap new];filter.owner=s;
        filter.bounds=CGRectMake(0,0,20,20);filter.enabled=YES;filter.generation=s.clickGeneration;
        CGEventRef down=CGEventCreateMouseEvent(NULL,kCGEventLeftMouseDown,CGPointMake(10,10),kCGMouseButtonLeft);
        CGEventRef up=CGEventCreateMouseEvent(NULL,kCGEventLeftMouseUp,CGPointMake(10,10),kCGMouseButtonLeft);
        CGEventSetIntegerValueField(down,kCGEventSourceUserData,LA_REMOTE_INPUT_MARKER);
        CGEventSetIntegerValueField(up,kCGEventSourceUserData,LA_REMOTE_INPUT_MARKER);
        assert(![filter filter:down down:YES] && ![filter filter:up down:NO] && clicks==1);
        /* Do not clear/reuse a tagged event: CoreGraphics can retain its
           cached source metadata. Physical input arrives as a fresh event. */
        CFRelease(down);
        down=CGEventCreateMouseEvent(NULL,kCGEventLeftMouseDown,CGPointMake(10,10),kCGMouseButtonLeft);
        assert(CGEventGetIntegerValueField(down,kCGEventSourceUserData)!=LA_REMOTE_INPUT_MARKER);
        assert([filter filter:down down:YES]);
        assert(![filter filter:up down:NO] && filter.pressed);
        CFRelease(up);
        up=CGEventCreateMouseEvent(NULL,kCGEventLeftMouseUp,CGPointMake(10,10),kCGMouseButtonLeft);
        assert(CGEventGetIntegerValueField(up,kCGEventSourceUserData)!=LA_REMOTE_INPUT_MARKER);
        assert([filter filter:up down:NO]);
        test_drain_main_queue();
        assert(clicks==2);
        assert([filter filter:down down:YES] && [filter filter:up down:NO]);
        la_indicator_hide(handle);
        int inputStatus=la_indicator_show(handle,texts[0]);
        assert(inputStatus==-2 || s.input!=nil);
        puts(inputStatus==-2 ? "SKIP live event tap: Accessibility unavailable; synthetic routing tested" :
          "PASS live event tap installed; physical routing requires the two-peer test");
        /* A queued local action from before hide must not affect a new show. */
        test_drain_main_queue();
        assert(clicks==2);CFRelease(down);CFRelease(up);
        puts("PASS native pointer filter: remote bypass, local press/release, mixed events, stale action rejected; no input posted");
        la_indicator_set_click(handle,test_click,&clicks,0);
        assert(s.panel.ignoresMouseEvents && ![s.view accessibilityPerformPress] && clicks==2);
        la_indicator_set_click(handle,test_click,&clicks,1);la_indicator_hide(handle);
        assert(![s.view accessibilityPerformPress] && clicks==2);
        la_indicator_set_click(handle,NULL,NULL,0);
        la_indicator_set_border(handle,CGMainDisplayID(),1);
        la_indicator_show(handle,texts[0]);assert(s.borderView.suspended && s.border.visible);
        test_border_pixels(s.borderView,YES);
        la_indicator_set_border(handle,CGMainDisplayID(),0);
        assert(!s.borderView.suspended);
        [s.border displayIfNeeded];test_border_pixels(s.borderView,NO);
        la_indicator_hide(handle);
        NSRect work[]={NSMakeRect(0,25,2560,1370),NSMakeRect(-1200,-300,1200,1880),
          NSMakeRect(1920,-1080,1920,1050)};
        for(unsigned i=0;i<sizeof(work)/sizeof(work[0]);i++) {
            NSRect f=indicator_frame(work[i],NSMakeSize(301,28),8);
            assert(NSContainsRect(work[i],f));
            assert(NSMaxY(work[i])-NSMaxY(f)==8);
            assert(fabs(NSMidX(work[i])-NSMidX(f))<=0.5);
        }
        la_indicator_close(handle);
        puts("PASS native session indicator: red/green perimeter, transparent input for remote clicks, show/hide, stable window ID, no focus, local/accessibility stop, opacity, fullscreen spaces, multi-monitor placement");
    }
    return 0;
}
#endif
