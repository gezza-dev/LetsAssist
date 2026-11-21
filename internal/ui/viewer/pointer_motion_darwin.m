//go:build darwin && cgo

#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include "_cgo_export.h"

void *observeViewerPointerMotion(uintptr_t window, uintptr_t viewer) {
    __weak NSWindow *target = (__bridge NSWindow *)(void *)window;
    NSEventMask mask = NSEventMaskMouseMoved | NSEventMaskLeftMouseDragged |
        NSEventMaskRightMouseDragged | NSEventMaskOtherMouseDragged;
    id token = [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *event) {
        NSWindow *viewerWindow = target;
        if (viewerWindow != nil && event.window == viewerWindow && viewerWindow.isKeyWindow) {
            NSView *content = viewerWindow.contentView;
            NSPoint point = [content convertPoint:event.locationInWindow fromView:nil];
            if (NSPointInRect(point, content.bounds)) {
                double x = point.x - NSMinX(content.bounds);
                double y = content.isFlipped ? point.y - NSMinY(content.bounds) : NSMaxY(content.bounds) - point.y;
                int buttonNumber = event.type == NSEventTypeMouseMoved ? -1 : (int)event.buttonNumber;
                letsAssistViewerPointerMoved(viewer, x, y, event.timestamp, buttonNumber);
            }
        }
        return event;
    }];
    return (__bridge_retained void *)token;
}

void removeViewerPointerMotionObserver(void *observer) {
    if (!observer) return;
    id token = (__bridge_transfer id)observer;
    if ([NSThread isMainThread]) {
        [NSEvent removeMonitor:token];
    } else {
        dispatch_sync(dispatch_get_main_queue(), ^{
            [NSEvent removeMonitor:token];
        });
    }
}

int viewerPointerInContent(uintptr_t window, double *x, double *y, int move) {
    NSWindow *viewer = (__bridge NSWindow *)(void *)window;
    NSView *content = viewer.contentView;
    if (!viewer.isKeyWindow || !viewer.isVisible || content == nil || NSEvent.pressedMouseButtons != 0)
        return 0;

    NSRect bounds = content.bounds;
    NSPoint current = [content convertPoint:viewer.mouseLocationOutsideOfEventStream fromView:nil];
    if (!NSPointInRect(current, bounds)) return 0;

    if (!move) {
        *x = current.x - NSMinX(bounds);
        *y = content.isFlipped ? current.y - NSMinY(bounds) : NSMaxY(bounds) - current.y;
        return 1;
    }

    NSPoint target = NSMakePoint(NSMinX(bounds) + *x,
        content.isFlipped ? NSMinY(bounds) + *y : NSMaxY(bounds) - *y);
    NSPoint screen = [viewer convertPointToScreen:[content convertPoint:target toView:nil]];
    CGRect primary = CGDisplayBounds(CGMainDisplayID());
    if (CGWarpMouseCursorPosition(CGPointMake(screen.x, CGRectGetMaxY(primary) - screen.y)) != kCGErrorSuccess)
        return 0;
    // Match GLFW's Cocoa cursor warp so local mouse input resumes immediately.
    CGAssociateMouseAndMouseCursorPosition(true);
    return 1;
}
