//go:build darwin && cgo

#import <AppKit/AppKit.h>
#include <stdint.h>
#include "_cgo_export.h"

void *observeFileWindowFocus(uintptr_t window, uintptr_t observer) {
    NSWindow *target = (__bridge NSWindow *)(void *)window;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id became = [center addObserverForName:NSWindowDidBecomeKeyNotification object:target queue:nil
        usingBlock:^(NSNotification *note) {
            letsAssistFileWindowFocusChanged(observer, 1);
        }];
    id resigned = [center addObserverForName:NSWindowDidResignKeyNotification object:target queue:nil
        usingBlock:^(NSNotification *note) {
            letsAssistFileWindowFocusChanged(observer, 0);
        }];
    letsAssistFileWindowFocusChanged(observer, target.isKeyWindow && target.isVisible);
    return (__bridge_retained void *)@[became, resigned];
}

void removeFileWindowFocusObserver(void *observer) {
    NSArray *tokens = (__bridge_transfer NSArray *)observer;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (id token in tokens) {
        [center removeObserver:token];
    }
}
