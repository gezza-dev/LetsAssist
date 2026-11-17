//go:build darwin && cgo

#import <AppKit/AppKit.h>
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
    id token = (__bridge_transfer id)observer;
    [NSEvent removeMonitor:token];
}
