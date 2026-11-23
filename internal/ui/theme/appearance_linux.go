//go:build linux && cgo

package theme

/*
#cgo LDFLAGS: -ldl
#include <dlfcn.h>
#include <stdint.h>
#include <string.h>

typedef void *(*fn_XOpenDisplay)(const char *);
typedef int (*fn_XCloseDisplay)(void *);
typedef unsigned long (*fn_XInternAtom)(void *, const char *, int);
typedef int (*fn_XChangeProperty)(void *, unsigned long, unsigned long, unsigned long, int, int, const unsigned char *, int);
typedef int (*fn_XDeleteProperty)(void *, unsigned long, unsigned long);
typedef int (*fn_XFlush)(void *);

static void laThemeSetX11Variant(uintptr_t winHandle, int mode) {
	if (!winHandle) return;
	static void *xlib = NULL;
	static fn_XOpenDisplay pOpen = NULL;
	static fn_XCloseDisplay pClose = NULL;
	static fn_XInternAtom pIntern = NULL;
	static fn_XChangeProperty pChange = NULL;
	static fn_XDeleteProperty pDelete = NULL;
	static fn_XFlush pFlush = NULL;
	static int loaded = 0;
	if (!loaded) {
		loaded = 1;
		xlib = dlopen("libX11.so.6", RTLD_LAZY | RTLD_LOCAL);
		if (xlib) {
			pOpen = (fn_XOpenDisplay)dlsym(xlib, "XOpenDisplay");
			pClose = (fn_XCloseDisplay)dlsym(xlib, "XCloseDisplay");
			pIntern = (fn_XInternAtom)dlsym(xlib, "XInternAtom");
			pChange = (fn_XChangeProperty)dlsym(xlib, "XChangeProperty");
			pDelete = (fn_XDeleteProperty)dlsym(xlib, "XDeleteProperty");
			pFlush = (fn_XFlush)dlsym(xlib, "XFlush");
		}
	}
	if (!pOpen || !pClose || !pIntern || !pChange || !pDelete || !pFlush) return;
	void *dpy = pOpen(NULL);
	if (!dpy) return;
	unsigned long prop = pIntern(dpy, "_GTK_THEME_VARIANT", 0);
	unsigned long utf8 = pIntern(dpy, "UTF8_STRING", 0);
	if (prop && utf8) {
		if (mode == 2) {
			pDelete(dpy, (unsigned long)winHandle, prop);
		} else {
			const char *val = (mode == 0) ? "light" : "dark";
			// PropModeReplace = 0
			pChange(dpy, (unsigned long)winHandle, prop, utf8, 8, 0, (const unsigned char *)val, (int)strlen(val));
		}
		pFlush(dpy);
	}
	pClose(dpy);
}
*/
import "C"

import (
	"sync"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
)

var (
	linuxAppearanceMu   sync.Mutex
	linuxAppearanceMode = ModeDark
	linuxTrackedWins    = map[uintptr]struct{}{}
)

func linuxModeCode(mode Mode) int {
	switch mode {
	case ModeLight:
		return 0
	case ModeSystem:
		return 2
	default:
		return 1
	}
}

// ApplyNativeAppearance updates _GTK_THEME_VARIANT on tracked Linux X11/XWayland windows.
func ApplyNativeAppearance(mode Mode) {
	linuxAppearanceMu.Lock()
	linuxAppearanceMode = mode
	handles := make([]uintptr, 0, len(linuxTrackedWins))
	for h := range linuxTrackedWins {
		handles = append(handles, h)
	}
	linuxAppearanceMu.Unlock()
	code := C.int(linuxModeCode(mode))
	for _, h := range handles {
		C.laThemeSetX11Variant(C.uintptr_t(h), code)
	}
}

// ConfigureNativeWindow tracks a Linux X11/XWayland window and sets _GTK_THEME_VARIANT.
func ConfigureNativeWindow(win fyne.Window) {
	if win == nil {
		return
	}
	if native, ok := win.(driver.NativeWindow); ok {
		native.RunNative(func(ctx any) {
			if x11, ok := ctx.(driver.X11WindowContext); ok && x11.WindowHandle != 0 {
				linuxAppearanceMu.Lock()
				linuxTrackedWins[x11.WindowHandle] = struct{}{}
				mode := linuxAppearanceMode
				linuxAppearanceMu.Unlock()
				C.laThemeSetX11Variant(C.uintptr_t(x11.WindowHandle), C.int(linuxModeCode(mode)))
			}
		})
	}
}
