/* Native cursor sampling; wire encoding remains in LetsAssistCursorProtocol. */
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#include <pthread.h>
#include <stdint.h>
#include "letsassist_display.h"
#include <math.h>
#include <string.h>
#include <stdio.h>
#include <assert.h>

static pthread_mutex_t cursorLock = PTHREAD_MUTEX_INITIALIZER;
static NSString *cursorDiagnostic;
static NSMutableSet *cursorDiagnosticMasks;
static NSCursor *sampledCursor;
static uint32_t sampledCursorMetrics[4];

/* A separate optional ABI keeps older native helpers usable. Output is bounded,
   top-down straight-alpha BGRA, matching the shared cursor protocol. */
int la_cursor_image(uint8_t *pixels,uint32_t capacity,uint32_t *metrics) {
    @autoreleasepool {
        pthread_mutex_lock(&cursorLock);
        NSCursor *cursor=sampledCursor;
        uint32_t sm[4];
        memcpy(sm,sampledCursorMetrics,sizeof(sm));
        pthread_mutex_unlock(&cursorLock);
        if(!cursor || !pixels || !metrics) return 0;
        uint32_t w=sm[0],h=sm[1];
        double scale=fmin(1.,96./fmax(w,h));
        w=MAX(1,llround(w*scale));h=MAX(1,llround(h*scale));
        if(capacity<w*h*4) return 0;
        memset(pixels,0,w*h*4);
        NSRect rect=NSMakeRect(0,0,w,h); /* Choose the matching Retina/vector representation. */
        CGImageRef image=[cursor.image CGImageForProposedRect:&rect context:nil hints:nil];
        if(!image) return 0;
        CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context=CGBitmapContextCreate(pixels,w,h,8,w*4,space,
            kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        if(!context) return 0;
        CGContextDrawImage(context,CGRectMake(0,0,w,h),image);CGContextRelease(context);
        for(uint32_t i=0;i<w*h;i++) {
            uint8_t *p=pixels+i*4;unsigned a=p[3],r=p[0],g=p[1],b=p[2];
            if(a>0 && a<255) { r=MIN(255,(r*255+a/2)/a);g=MIN(255,(g*255+a/2)/a);b=MIN(255,(b*255+a/2)/a); }
            p[0]=b;p[1]=g;p[2]=r;
        }
        metrics[0]=w;metrics[1]=h;
        metrics[2]=MIN(w-1,llround(sm[2]*scale));
        metrics[3]=MIN(h-1,llround(sm[3]*scale));
        return (int)(w*h*4);
    }
}

/* Compare the opaque glyph at native resolution before normalization.
   Resizing a padded snapshot to64 first aliases its outline differently from
   the unpadded PDF, and the system's translucent shadow shifts its bounds. */
static NSData *cursorMask(NSImage *image) {
    if(!image) return nil;
    int width=MIN(512,MAX(1,(int)ceil(image.size.width*2)));
    int height=MIN(512,MAX(1,(int)ceil(image.size.height*2)));
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:width*4 bitsPerPixel:32];
    if(!bitmap) return nil;
    memset(bitmap.bitmapData,0,width*height*4);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    [image drawInRect:NSMakeRect(0,0,width,height) fromRect:NSZeroRect
        operation:NSCompositingOperationCopy fraction:1 respectFlipped:NO hints:nil];
    [NSGraphicsContext restoreGraphicsState];
    const uint8_t *p=bitmap.bitmapData;
    int left=width,right=-1,bottom=height,top=-1;
    for(int y=0;y<height;y++) for(int x=0;x<width;x++) if(p[(y*width+x)*4+3]>=192) {
        left=MIN(left,x);right=MAX(right,x);bottom=MIN(bottom,y);top=MAX(top,y);
    }
    if(right<left || top<bottom) return nil;
    uint8_t mask[4096];
    for(int y=0;y<64;y++) for(int x=0;x<64;x++) {
        int sx=left+x*(right-left+1)/64,sy=bottom+y*(top-bottom+1)/64;
        mask[y*64+x]=p[(sy*width+sx)*4+3]>=192 ? 255 : 0;
    }
    return [NSData dataWithBytes:mask length:sizeof(mask)];
}
static void addCursorReference(NSMutableArray *refs,NSCursor *cursor,uint32_t shape) {
    NSData *mask=cursorMask(cursor.image);
    if(mask) [refs addObject:@{ @"mask":mask,@"shape":@(shape) }];
}
static NSCursor *legacyWindowCursor(NSString *name) {
    /* Optional OS-owned images for pre15, also used as a fallback by SDL.
       No private selectors and no Apple assets copied into the app bundle.
       Missing/invalid resources simply leave this reference unavailable. */
    NSString *base=@"/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/Versions/A/Resources/cursors";
    NSString *dir=[base stringByAppendingPathComponent:name];
    NSImage *image=[[NSImage alloc] initWithContentsOfFile:[dir stringByAppendingPathComponent:@"cursor.pdf"]];
    if(!image || !image.isValid) return nil;
    NSDictionary *info=[NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:@"info.plist"]];
    if([info[@"frames"] integerValue]>1) return nil;
    return [[NSCursor alloc] initWithImage:image hotSpot:NSMakePoint([info[@"hotx"] doubleValue],[info[@"hoty"] doubleValue])];
}
static NSImage *rasterCursorImage(NSImage *image,int scale,BOOL withShadow,BOOL padding) {
    int margin=padding?8:0;
    int width=(int)ceil(image.size.width*scale)+margin*2;
    int height=(int)ceil(image.size.height*scale)+margin*2;
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:width*4 bitsPerPixel:32];
    memset(bitmap.bitmapData,0,width*height*4);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    if(withShadow) {
    NSShadow *shadow=[NSShadow new];shadow.shadowOffset=NSMakeSize(0,-scale);
    shadow.shadowBlurRadius=2*scale;shadow.shadowColor=[NSColor colorWithWhite:0 alpha:0.45];[shadow set];
    }
    [image drawInRect:NSMakeRect(margin,margin,width-margin*2,height-margin*2) fromRect:NSZeroRect
        operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:NO hints:nil];
    [NSGraphicsContext restoreGraphicsState];
    return [[NSImage alloc] initWithData:bitmap.TIFFRepresentation];
}
static NSArray *cursorReferences(void) {
    static NSArray *references;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *refs=[NSMutableArray array];
        NSArray<NSCursor *> *known=@[NSCursor.arrowCursor,NSCursor.IBeamCursor,
            NSCursor.crosshairCursor,NSCursor.resizeLeftRightCursor,
            NSCursor.resizeUpDownCursor,NSCursor.closedHandCursor,
            NSCursor.operationNotAllowedCursor,NSCursor.pointingHandCursor,
            NSCursor.openHandCursor,NSCursor.IBeamCursorForVerticalLayout,
            NSCursor.resizeLeftCursor,NSCursor.resizeRightCursor,
            NSCursor.resizeUpCursor,NSCursor.resizeDownCursor];
        const uint32_t shapes[]={0,1,3,7,8,9,10,11,11,1,7,7,8,8};
        for(NSUInteger i=0;i<known.count;i++) addCursorReference(refs,known[i],shapes[i]);
        NSArray<NSString *> *names=@[@"resizeeastwest",@"resizenorthsouth",
          @"resizenorthwestsoutheast",@"resizenortheastsouthwest",
          @"resizeeast",@"resizewest",@"resizenorth",@"resizesouth",
          @"resizenorthwest",@"resizesoutheast",@"resizenortheast",@"resizesouthwest"];
        const uint32_t legacyShapes[]={7,8,5,6,7,7,8,8,5,5,6,6};
        for(NSUInteger i=0;i<names.count;i++) {
            NSCursor *legacy=legacyWindowCursor(names[i]);
            addCursorReference(refs,legacy,legacyShapes[i]);
            if(!legacy) continue;
            /* Snapshots are rasterized at the user's display scale. Include
               native 1x/2x glyphs instead of widening the match tolerance. */
            for(int scale=1;scale<=2;scale++) for(int variant=0;variant<3;variant++) {
                NSImage *image=rasterCursorImage(legacy.image,scale,variant==2,variant!=0);
                addCursorReference(refs,[[NSCursor alloc] initWithImage:image hotSpot:legacy.hotSpot],legacyShapes[i]);
            }
        }
        if(@available(macOS 15.0,*)) {
            const NSCursorFrameResizePosition positions[]={NSCursorFrameResizePositionTop,
              NSCursorFrameResizePositionBottom,NSCursorFrameResizePositionLeft,
              NSCursorFrameResizePositionRight,NSCursorFrameResizePositionTopLeft,
              NSCursorFrameResizePositionBottomRight,NSCursorFrameResizePositionTopRight,
              NSCursorFrameResizePositionBottomLeft};
            const uint32_t frameShapes[]={8,8,7,7,5,5,6,6};
            for(unsigned i=0;i<8;i++) for(unsigned directions=1;directions<=3;directions++)
                addCursorReference(refs,[NSCursor frameResizeCursorFromPosition:positions[i]
                    inDirections:directions],frameShapes[i]);
            for(unsigned directions=1;directions<=3;directions++) {
                addCursorReference(refs,[NSCursor columnResizeCursorInDirections:directions],7);
                addCursorReference(refs,[NSCursor rowResizeCursorInDirections:directions],8);
            }
        }
        references=[refs copy];
    });
    return references;
}
static uint32_t cursorShapeDetailed(NSCursor *cursor,unsigned *score) {
    if(score) *score=UINT32_MAX;
    NSData *mask=cursorMask(cursor.image);
    if(!mask) return 0;
    NSArray *refs=cursorReferences();
    for(NSDictionary *ref in refs) if([mask isEqualToData:ref[@"mask"]]) {
        if(score) *score=0;
        return [ref[@"shape"] unsignedIntValue];
    }
    /* Strict silhouette overlap tolerates small rasterization differences.
       Never infer resize from pointer position or window geometry. */
    const uint8_t *p=mask.bytes;unsigned best=UINT32_MAX;uint32_t shape=0;
    for(NSDictionary *ref in refs) {
        const uint8_t *q=[ref[@"mask"] bytes];unsigned different=0,occupied=0;
        for(unsigned i=0;i<4096;i++) { different+=p[i]!=q[i];occupied+=(p[i]||q[i]); }
        unsigned loss=occupied ? different*10000/occupied : UINT32_MAX;
        if(loss<best) { best=loss;shape=[ref[@"shape"] unsignedIntValue]; }
    }
    if(score) *score=best;
    return best<=400 ? shape : 0;
}
#ifdef LETSASSIST_CURSOR_TEST
static uint32_t cursorShape(NSCursor *cursor) {return cursorShapeDetailed(cursor,NULL);}
#endif
static void noteCursorDiagnostic(NSCursor *cursor,uint32_t shape,unsigned score,BOOL available) {
    /* Bounded cursor-only diagnostics. No desktop pixels or pointer positions. */
    if(!cursorDiagnosticMasks) cursorDiagnosticMasks=[NSMutableSet new];
    if(cursorDiagnosticMasks.count>=16) return;
    NSData *mask=cursorMask(cursor.image);
    id key=available ? (id)(mask ?: [NSData data]) : (id)@"system-cursor-nil";
    if([cursorDiagnosticMasks containsObject:key]) return;
    [cursorDiagnosticMasks addObject:key];
    NSMutableString *bits=[NSMutableString string];
    if(shape==0 && score!=0 && mask.length==4096) {
        const uint8_t *p=mask.bytes;
        for(unsigned i=0;i<4096;i+=8) {
            unsigned byte=0;
            for(unsigned j=0;j<8;j++) byte=(byte<<1)|(p[i+j]!=0);
            [bits appendFormat:@"%02x",byte];
        }
    }
    cursorDiagnostic=[NSString stringWithFormat:@"Native cursor sample: available=%d shape=%u loss=%u references=%lu size=%.0fx%.0f opaque-mask=%@",
        available,shape,score,(unsigned long)cursorReferences().count,
        cursor.image.size.width,cursor.image.size.height,bits];
}
int la_cursor_diagnostic(char *buffer,uint32_t capacity) {
    @autoreleasepool {
        pthread_mutex_lock(&cursorLock);
        if(!buffer || capacity<2 || !cursorDiagnostic) {
            pthread_mutex_unlock(&cursorLock);
            return 0;
        }
        snprintf(buffer,capacity,"%s",cursorDiagnostic.UTF8String);
        cursorDiagnostic=nil;
        pthread_mutex_unlock(&cursorLock);
        return 1;
    }
}
static int la_cursor_read_impl(uint32_t display,uint32_t *state) {
    @autoreleasepool {
    if(!NSApp) [NSApplication sharedApplication];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSCursor *cursor=NSCursor.currentSystemCursor;
#pragma clang diagnostic pop
    BOOL available=cursor!=nil;
    if(!cursor) cursor=NSCursor.arrowCursor; /* Position remains available on older macOS. */
    CGEventRef event=CGEventCreate(NULL);
    if(!event) return 0;
    CGPoint p=CGEventGetLocation(event);CFRelease(event);
    CGRect region=CGDisplayBounds(display);
    if(region.size.width<=1 || region.size.height<=1) return 0;
    uint32_t width,height;la_display_pixel_size(display,&width,&height);
    double sx=width/region.size.width;
    double sy=height/region.size.height;
    NSSize size=cursor.image.size;NSPoint hot=cursor.hotSpot;
    state[0]=CGRectContainsPoint(region,p);
    state[1]=(uint32_t)llround(fmax(0,fmin(1,(p.x-region.origin.x)/(region.size.width-1)))*65535);
    state[2]=(uint32_t)llround(fmax(0,fmin(1,(p.y-region.origin.y)/(region.size.height-1)))*65535);
    unsigned score=0;
    pthread_mutex_lock(&cursorLock);
    state[3]=cursorShapeDetailed(cursor,&score);
    noteCursorDiagnostic(cursor,state[3],score,available);
    state[4]=(uint32_t)fmax(1,fmin(512,llround(size.width*sx)));
    state[5]=(uint32_t)fmax(1,fmin(512,llround(size.height*sy)));
    state[6]=(uint32_t)fmax(0,fmin(state[4]-1,llround(hot.x*sx)));
    state[7]=(uint32_t)fmax(0,fmin(state[5]-1,llround(hot.y*sy)));
    sampledCursor=cursor;
    memcpy(sampledCursorMetrics,state+4,sizeof(sampledCursorMetrics));
    pthread_mutex_unlock(&cursorLock);
    return 1;
    }
}
int la_cursor_read(uint32_t display,uint32_t *state) {
    if(!state) return 0;
    if([NSThread isMainThread] || !NSApp || ![NSApp isRunning]) {
        return la_cursor_read_impl(display,state);
    }
    typedef struct { uint32_t v[8]; } LACursorState;
    __block int ok=0;
    __block LACursorState localState={{0}};
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(),^{
        ok=la_cursor_read_impl(display,localState.v);
        dispatch_semaphore_signal(sem);
    });
    if(dispatch_semaphore_wait(sem,dispatch_time(DISPATCH_TIME_NOW,50*NSEC_PER_MSEC))!=0) {
        return 0;
    }
    if(ok) memcpy(state,localState.v,sizeof(localState.v));
    return ok;
}
#ifdef LETSASSIST_CURSOR_TEST
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        if(cursorShape(NSCursor.arrowCursor)!=0 || cursorShape(NSCursor.IBeamCursor)!=1 ||
           cursorShape(NSCursor.pointingHandCursor)!=11 || cursorShape(NSCursor.resizeLeftRightCursor)!=7)
            return 1;
        const NSArray *names=@[@"resizeeastwest",@"resizenorthsouth",@"resizenorthwestsoutheast",@"resizenortheastsouthwest"];
        const uint32_t shapes[]={7,8,5,6};
        unsigned legacy=0;
        for(unsigned i=0;i<4;i++) {
            NSCursor *c=legacyWindowCursor(names[i]);
            if(!c) continue;
            NSImage *clone=[[NSImage alloc] initWithData:c.image.TIFFRepresentation];
            NSCursor *snapshot=[[NSCursor alloc] initWithImage:clone hotSpot:c.hotSpot];
            unsigned score=0;
            if(cursorShapeDetailed(snapshot,&score)!=shapes[i]) {
                fprintf(stderr,"Legacy snapshot %s score=%u\n",[names[i] UTF8String],score);
                return 3;
            }
            for(int scale=1;scale<=2;scale++) {
                NSImage *shadowed=rasterCursorImage(c.image,scale,YES,YES);
                NSCursor *raster=[[NSCursor alloc] initWithImage:shadowed hotSpot:c.hotSpot];
                uint32_t actual=cursorShapeDetailed(raster,&score);
                if(actual!=shapes[i]) {
                    fprintf(stderr,"Shadowed legacy snapshot %s scale=%d expected=%u actual=%u score=%u\n",
                        [names[i] UTF8String],scale,shapes[i],actual,score);
                    return 6;
                }
            }
            legacy++;
        }
        if(@available(macOS 15.0,*)) {
            const NSCursorFrameResizePosition pos[]={NSCursorFrameResizePositionLeft,
                NSCursorFrameResizePositionTop,NSCursorFrameResizePositionTopLeft,NSCursorFrameResizePositionTopRight};
            for(unsigned i=0;i<4;i++) for(unsigned d=1;d<=3;d++)
                if(cursorShape([NSCursor frameResizeCursorFromPosition:pos[i] inDirections:d])!=shapes[i]) return 4;
        }
        NSImage *unknown=[[NSImage alloc] initWithSize:NSMakeSize(32,32)];
        [unknown lockFocus];[[NSColor blackColor] setFill];NSRectFill(NSMakeRect(0,0,32,32));[unknown unlockFocus];
        if(cursorShape([[NSCursor alloc] initWithImage:unknown hotSpot:NSZeroPoint])!=0) return 5;
        uint32_t state[8];int ok=la_cursor_read(CGMainDisplayID(),state);
        uint8_t pixels[96*96*4];uint32_t metrics[4];
        int bytes=la_cursor_image(pixels,sizeof(pixels),metrics);
        assert(bytes>0 && bytes==(int)(metrics[0]*metrics[1]*4));
        assert(metrics[0]<=96 && metrics[1]<=96 && metrics[2]<metrics[0] && metrics[3]<metrics[1]);
        assert(la_cursor_image(pixels,1,metrics)==0);
        char diagnostic[2048];
        if(!la_cursor_diagnostic(diagnostic,sizeof(diagnostic)) ||
           la_cursor_diagnostic(diagnostic,sizeof(diagnostic))) return 7;
        printf("PASS standard/window-edge/diagonal snapshot cursor classification; legacy resources=%u; system cursor available=%d\n",legacy,ok);
        return ok?0:2;
    }
}
#endif
