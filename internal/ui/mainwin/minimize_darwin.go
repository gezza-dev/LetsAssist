//go:build darwin && cgo

package mainwin

/*
#cgo CFLAGS: -x objective-c
#cgo LDFLAGS: -framework AppKit
#import <AppKit/AppKit.h>
#include <stdint.h>

static void minimizeWindow(uintptr_t handle) {
	@autoreleasepool {
		NSWindow *window = (NSWindow *)handle;
		[window miniaturize:nil];
	}
}
static void restoreWindow(uintptr_t handle) {
	@autoreleasepool {
		NSWindow *window = (NSWindow *)handle;
		if (window.isMiniaturized) {
			[window deminiaturize:nil];
		}
	}
}

static void centerMainWindowInVisibleFrame(uintptr_t handle) {
	@autoreleasepool {
		NSWindow *window = (NSWindow *)handle;
		NSScreen *screen = window.screen ?: NSScreen.mainScreen;
		if (!screen) return;
		NSRect area = screen.visibleFrame;
		NSRect frame = window.frame;
		NSPoint origin = NSMakePoint(
			round(NSMidX(area) - NSWidth(frame) / 2),
			round(NSMidY(area) - NSHeight(frame) / 2));
		[window setFrameOrigin:origin];
	}
}
*/
import "C"

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
)

// Called on the Fyne UI thread after the incoming session reaches Ready.
func (mw *MainWindow) minimizeIncomingWindow() {
	if native, ok := mw.win.(driver.NativeWindow); ok {
		native.RunNative(func(ctx any) {
			if mac, ok := ctx.(driver.MacWindowContext); ok && mac.NSWindow != 0 {
				C.minimizeWindow(C.uintptr_t(mac.NSWindow))
			}
		})
	}
}

func centerMainWindow(win fyne.Window) {
	if native, ok := win.(driver.NativeWindow); ok {
		native.RunNative(func(ctx any) {
			if mac, ok := ctx.(driver.MacWindowContext); ok && mac.NSWindow != 0 {
				C.centerMainWindowInVisibleFrame(C.uintptr_t(mac.NSWindow))
			}
		})
	}
}

func (mw *MainWindow) restoreIncomingWindow() {
	if native, ok := mw.win.(driver.NativeWindow); ok {
		native.RunNative(func(ctx any) {
			if mac, ok := ctx.(driver.MacWindowContext); ok && mac.NSWindow != 0 {
				C.restoreWindow(C.uintptr_t(mac.NSWindow))
			}
		})
	}
}
