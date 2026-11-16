//go:build darwin

package i18n

/*
#cgo LDFLAGS: -framework CoreFoundation
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>

static int la_macos_preferred_lang(char *buf, int cap) {
    if (!buf || cap < 3) return 0;
    buf[0] = '\0';
    CFArrayRef langs = CFLocaleCopyPreferredLanguages();
    if (!langs) return 0;
    int ok = 0;
    if (CFArrayGetCount(langs) > 0) {
        CFStringRef first = (CFStringRef)CFArrayGetValueAtIndex(langs, 0);
        if (first && CFStringGetCString(first, buf, cap, kCFStringEncodingUTF8)) {
            ok = 1;
        }
    }
    CFRelease(langs);
    return ok;
}
*/
import "C"
import "unsafe"

func detectOSPreferredLanguages() []string {
	var buf [64]C.char
	if C.la_macos_preferred_lang(&buf[0], 64) != 0 {
		return []string{C.GoString((*C.char)(unsafe.Pointer(&buf[0])))}
	}
	return nil
}
