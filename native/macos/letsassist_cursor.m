/* Native cursor sampling; wire encoding remains in LetsAssistCursorProtocol. */
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#include <stdint.h>
#include "letsassist_display.h"
#include <math.h>
#include <string.h>

static NSData *cursorPixels(NSImage *image) {
    if(!image) return nil;
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:64 pixelsHigh:64 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:256 bitsPerPixel:32];
    memset(bitmap.bitmapData,0,16384);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    [image drawInRect:NSMakeRect(0,0,64,64) fromRect:NSZeroRect
        operation:NSCompositingOperationCopy fraction:1 respectFlipped:NO hints:nil];
    [NSGraphicsContext restoreGraphicsState];
    return [NSData dataWithBytes:bitmap.bitmapData length:16384];
}
static uint32_t cursorShape(NSCursor *cursor) {
    /* currentSystemCursor is an image/hotspot snapshot, not a standard cursor
       object. Compare rendered images, not object identity or TIFF metadata. */
    NSArray<NSCursor *> *known=@[NSCursor.arrowCursor,NSCursor.IBeamCursor,
        NSCursor.crosshairCursor,NSCursor.resizeLeftRightCursor,
        NSCursor.resizeUpDownCursor,NSCursor.closedHandCursor,
        NSCursor.operationNotAllowedCursor,NSCursor.pointingHandCursor,
        NSCursor.openHandCursor,NSCursor.IBeamCursorForVerticalLayout];
    const uint32_t shapes[]={0,1,3,7,8,9,10,11,11,1};
    static NSArray<NSData *> *references;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<NSData *> *images=[NSMutableArray array];
        for(NSCursor *item in known) [images addObject:cursorPixels(item.image)];
        references=[images copy];
    });
    NSData *pixels=cursorPixels(cursor.image);
    for(NSUInteger i=0;i<known.count;i++)
        if([pixels isEqualToData:references[i]]) return shapes[i];
    return 0; /* Same unknown-shape fallback as the Windows backend. */
}
int la_cursor_read(uint32_t display,uint32_t *state) {
    @autoreleasepool {
    if(!NSApp) [NSApplication sharedApplication];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSCursor *cursor=NSCursor.currentSystemCursor;
#pragma clang diagnostic pop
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
    state[3]=cursorShape(cursor);
    state[4]=(uint32_t)fmax(1,fmin(512,llround(size.width*sx)));
    state[5]=(uint32_t)fmax(1,fmin(512,llround(size.height*sy)));
    state[6]=(uint32_t)fmax(0,fmin(state[4]-1,llround(hot.x*sx)));
    state[7]=(uint32_t)fmax(0,fmin(state[5]-1,llround(hot.y*sy)));
    return 1;
    }
}
#ifdef LETSASSIST_CURSOR_TEST
#include <stdio.h>
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        if(cursorShape(NSCursor.arrowCursor)!=0 || cursorShape(NSCursor.IBeamCursor)!=1 ||
           cursorShape(NSCursor.pointingHandCursor)!=11 || cursorShape(NSCursor.resizeLeftRightCursor)!=7)
            return 1;
        uint32_t state[8];int ok=la_cursor_read(CGMainDisplayID(),state);
        printf("PASS standard cursor image classification; system cursor available=%d\n",ok);
        return ok?0:2;
    }
}
#endif
