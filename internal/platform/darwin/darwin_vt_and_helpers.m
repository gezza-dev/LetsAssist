//go:build darwin

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CoreImage/CoreImage.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#include "darwin_bridge.h"

/* --- Main-thread AppKit dispatch helper --- */

static void wake_appkit_event_loop(void) {
    CFRunLoopWakeUp(CFRunLoopGetMain());
    if (NSApp) {
        NSEvent *ev = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                         location:NSMakePoint(0, 0)
                                    modifierFlags:0
                                        timestamp:0
                                     windowNumber:0
                                          context:nil
                                          subtype:0
                                            data1:0
                                            data2:0];
        if (ev) {
            [NSApp postEvent:ev atStart:YES];
        }
    }
}

static void run_on_main_sync(dispatch_block_t block) {
    if ([NSThread isMainThread]) {
        @autoreleasepool {
            block();
        }
        return;
    }
    if (!NSApp) {
        return;
    }
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            block();
        }
        dispatch_semaphore_signal(done);
    });
    wake_appkit_event_loop();
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
}

static atomic_int g_indicator_escape = 0;

static void on_indicator_escape(void *ctx) {
    (void)ctx;
    atomic_store(&g_indicator_escape, 1);
}

void *la_mac_indicator_open_mt(uint32_t *outWindowID, uint8_t background, uint8_t opacity, uint8_t ink, uint8_t inkOpacity) {
    __block void *handle = NULL;
    __block uint32_t wid = 0;
    run_on_main_sync(^{
        if (!NSApp) {
            [NSApplication sharedApplication];
        }
        handle = la_indicator_open(12, 5, 8, 235);
        if (handle) {
            wid = la_indicator_window(handle);
            la_indicator_set_escape(handle, on_indicator_escape, background, opacity, ink, inkOpacity);
        }
    });
    if (outWindowID) *outWindowID = wid;
    return handle;
}

int la_mac_indicator_show_mt(void *handle, const char *text) {
    if (!handle) return -1;
    NSString *caption = text ? [NSString stringWithUTF8String:text] : @"";
    __block int status = -1;
    run_on_main_sync(^{
        atomic_store(&g_indicator_escape, 0);
        status = la_indicator_show(handle, caption.UTF8String);
    });
    return status;
}

void la_mac_indicator_hide_mt(void *handle) {
    if (!handle) return;
    run_on_main_sync(^{
        la_indicator_hide(handle);
    });
}

void la_mac_indicator_close_mt(void *handle) {
    if (!handle) return;
    run_on_main_sync(^{
        la_indicator_close(handle);
    });
}

int la_mac_indicator_poll_escape(void) {
    return atomic_exchange(&g_indicator_escape, 0);
}

int la_mac_os_major_version(void) {
    return (int)[NSProcessInfo processInfo].operatingSystemVersion.majorVersion;
}

void *la_mac_wallpaper_open_mt(void) {
    __block void *h = NULL;
    run_on_main_sync(^{
        if (!NSApp) {
            [NSApplication sharedApplication];
        }
        h = la_wallpaper_open();
    });
    return h;
}

int la_mac_wallpaper_hide_mt(void *handle) {
    if (!handle) return -1;
    __block int rc = -1;
    run_on_main_sync(^{
        rc = la_wallpaper_hide(handle);
    });
    return rc;
}

int la_mac_wallpaper_restore_mt(void *handle) {
    if (!handle) return -1;
    __block int rc = -1;
    run_on_main_sync(^{
        rc = la_wallpaper_restore(handle);
    });
    return rc;
}

void la_mac_wallpaper_close_mt(void *handle) {
    if (!handle) return;
    run_on_main_sync(^{
        la_wallpaper_close(handle);
    });
}

double la_mac_seconds_since_local_mouse(void) {
    /* kCGEventSourceStateHIDSystemState queries physical HID hardware only,
       excluding synthetic CGEventPost events injected by remote control. */
    double moved = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGEventMouseMoved);
    double dragged = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGEventLeftMouseDragged);
    return moved < dragged ? moved : dragged;
}

/* --- Display Mode Enumeration & Switching --- */

int la_mac_list_display_modes(uint32_t displayID, LAMacDisplayMode *outModes, int maxModes) {
    CGDirectDisplayID disp = displayID ? displayID : CGMainDisplayID();
    CGDisplayModeRef current = CGDisplayCopyDisplayMode(disp);
    NSDictionary *opts = @{ (__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes: @YES };
    CFArrayRef all = CGDisplayCopyAllDisplayModes(disp, (__bridge CFDictionaryRef)opts);
    if (!all) {
        if (current) CFRelease(current);
        return 0;
    }

    uint32_t curW = current ? (uint32_t)CGDisplayModeGetWidth(current) : 0;
    uint32_t curH = current ? (uint32_t)CGDisplayModeGetHeight(current) : 0;
    uint32_t curPW = current ? (uint32_t)CGDisplayModeGetPixelWidth(current) : 0;
    uint32_t curPH = current ? (uint32_t)CGDisplayModeGetPixelHeight(current) : 0;

    CFIndex total = CFArrayGetCount(all);
    int written = 0;
    /* Always include the current mode first so displays with >maxModes (Retina/ProMotion)
       never truncate it and Restore() can always return to the original mode. */
    if (current && curW >= 640 && curH >= 480 && maxModes > 0) {
        outModes[0].width = curW;
        outModes[0].height = curH;
        outModes[0].pixel_width = curPW;
        outModes[0].pixel_height = curPH;
        outModes[0].is_current = 1;
        written = 1;
    }
    for (CFIndex i = 0; i < total && written < maxModes; i++) {
        CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex(all, i);
        if (!m || !CGDisplayModeIsUsableForDesktopGUI(m)) continue;
        uint32_t w = (uint32_t)CGDisplayModeGetWidth(m);
        uint32_t h = (uint32_t)CGDisplayModeGetHeight(m);
        uint32_t pw = (uint32_t)CGDisplayModeGetPixelWidth(m);
        uint32_t ph = (uint32_t)CGDisplayModeGetPixelHeight(m);
        if (w < 640 || h < 480) continue;

        int dup = 0;
        for (int j = 0; j < written; j++) {
            if (outModes[j].width == w && outModes[j].height == h &&
                outModes[j].pixel_width == pw && outModes[j].pixel_height == ph) {
                dup = 1;
                break;
            }
        }
        if (dup) continue;

        outModes[written].width = w;
        outModes[written].height = h;
        outModes[written].pixel_width = pw;
        outModes[written].pixel_height = ph;
        outModes[written].is_current = (w == curW && h == curH && pw == curPW && ph == curPH) ? 1 : 0;
        written++;
    }

    CFRelease(all);
    if (current) CFRelease(current);
    return written;
}

int la_mac_apply_display_mode(uint32_t displayID, uint32_t width, uint32_t height,
                              uint32_t pixelWidth, uint32_t pixelHeight) {
    CGDirectDisplayID disp = displayID ? displayID : CGMainDisplayID();
    NSDictionary *opts = @{ (__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes: @YES };
    CFArrayRef all = CGDisplayCopyAllDisplayModes(disp, (__bridge CFDictionaryRef)opts);
    if (!all) return -1;

    CGDisplayModeRef best = NULL;
    double bestRefresh = -1.0;
    CFIndex total = CFArrayGetCount(all);
    for (CFIndex i = 0; i < total; i++) {
        CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex(all, i);
        if (!m || !CGDisplayModeIsUsableForDesktopGUI(m)) continue;
        if ((uint32_t)CGDisplayModeGetWidth(m) == width &&
            (uint32_t)CGDisplayModeGetHeight(m) == height &&
            (uint32_t)CGDisplayModeGetPixelWidth(m) == pixelWidth &&
            (uint32_t)CGDisplayModeGetPixelHeight(m) == pixelHeight) {
            double hz = CGDisplayModeGetRefreshRate(m);
            if (!best || hz > bestRefresh) {
                best = m;
                bestRefresh = hz;
            }
        }
    }

    int rc = -1;
    if (best) {
        CGDisplayConfigRef cfg = NULL;
        if (CGBeginDisplayConfiguration(&cfg) == kCGErrorSuccess) {
            if (CGConfigureDisplayWithDisplayMode(cfg, disp, best, NULL) == kCGErrorSuccess &&
                CGCompleteDisplayConfiguration(cfg, kCGConfigureForSession) == kCGErrorSuccess) {
                rc = 0;
            } else {
                CGCancelDisplayConfiguration(cfg);
            }
        }
    }
    CFRelease(all);
    return rc;
}

int la_mac_display_layout(uint32_t displayID, uint32_t *outHeight, uint32_t *outTopInset) {
    if (!outHeight || !outTopInset) return -1;
    *outHeight = 0;
    *outTopInset = 0;
    CGDirectDisplayID disp = displayID ? displayID : CGMainDisplayID();
    __block uint32_t height = 0;
    __block uint32_t topInset = 0;
    __block int found = 0;

    void (^readLayout)(void) = ^{
        @autoreleasepool {
            NSArray<NSScreen *> *screens = [NSScreen screens];
            for (NSScreen *screen in screens) {
                NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
                if (!num || num.unsignedIntValue != disp) continue;
                NSRect frame = screen.frame;
                NSRect work = screen.visibleFrame;
                double top = [NSStatusBar systemStatusBar].thickness;
                double workInset = (frame.origin.y + frame.size.height) - (work.origin.y + work.size.height);
                if (workInset > top) top = workInset;
                CGRect logicalBounds = CGDisplayBounds(disp);
                long h = lround(logicalBounds.size.height);
                if (h < 1) h = lround(frame.size.height);
                if (h < 1) h = 1;
                long inset = (long)ceil(top);
                if (inset < 0) inset = 0;
                if (inset > h / 4) inset = h / 4;
                height = (uint32_t)h;
                topInset = (uint32_t)inset;
                found = 1;
                break;
            }
        }
    };

    if ([NSThread isMainThread]) {
        readLayout();
    } else {
        dispatch_sync(dispatch_get_main_queue(), readLayout);
    }
    if (!found) {
        CGRect logicalBounds = CGDisplayBounds(disp);
        long h = lround(logicalBounds.size.height);
        if (h > 0) {
            height = (uint32_t)h;
            topInset = 0;
            found = 1;
        }
    }
    if (!found || height == 0) return -1;
    *outHeight = height;
    *outTopInset = topInset;
    return 0;
}

/* --- CVPixelBuffer NV12 & RGBA extraction --- */

int la_mac_cvbuf_copy_nv12(void *cvPixelBuffer,
                           uint8_t *dstY, int dstYCap, int *outYStride,
                           uint8_t *dstUV, int dstUVCap, int *outUVStride,
                           uint32_t *outW, uint32_t *outH) {
    if (!cvPixelBuffer) return -1;
    CVPixelBufferRef pb = (CVPixelBufferRef)cvPixelBuffer;
    OSType fmt = CVPixelBufferGetPixelFormatType(pb);
    if (fmt != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
        fmt != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
        return -2;
    }
    if (CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) {
        return -1;
    }
    uint32_t w = (uint32_t)CVPixelBufferGetWidth(pb);
    uint32_t h = (uint32_t)CVPixelBufferGetHeight(pb);
    uint8_t *srcY = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
    size_t srcYStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    uint8_t *srcUV = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1);
    size_t srcUVStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);

    uint32_t uvH = (h + 1) / 2;
    if (!srcY || !srcUV || dstYCap < (int)(w * h) || dstUVCap < (int)(w * uvH)) {
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        return -3;
    }

    for (uint32_t row = 0; row < h; row++) {
        memcpy(dstY + (size_t)row * w, srcY + (size_t)row * srcYStride, w);
    }
    for (uint32_t row = 0; row < uvH; row++) {
        memcpy(dstUV + (size_t)row * w, srcUV + (size_t)row * srcUVStride, w);
    }
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);

    *outYStride = (int)w;
    *outUVStride = (int)w;
    *outW = w;
    *outH = h;
    return 0;
}

int la_mac_cvbuf_copy_rgba(void *cvPixelBuffer, uint8_t *dstRGBA, int dstCap, int dstStride) {
    if (!cvPixelBuffer || !dstRGBA) return -1;
    @autoreleasepool {
        CVPixelBufferRef pb = (CVPixelBufferRef)cvPixelBuffer;
        size_t w = CVPixelBufferGetWidth(pb);
        size_t h = CVPixelBufferGetHeight(pb);
        if (w == 0 || h == 0 || dstStride < (int)(w * 4) || dstCap < (int)((h - 1) * (size_t)dstStride + w * 4)) {
            return -1;
        }
        static CIContext *ciCtx = nil;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            ciCtx = [CIContext contextWithOptions:@{ kCIContextUseSoftwareRenderer: @NO }];
        });
        CIImage *img = [CIImage imageWithCVPixelBuffer:pb];
        if (!img || !ciCtx) return -1;
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        [ciCtx render:img
             toBitmap:dstRGBA
             rowBytes:dstStride
               bounds:CGRectMake(0, 0, w, h)
               format:kCIFormatRGBA8
           colorSpace:cs];
        CGColorSpaceRelease(cs);
        return 0;
    }
}

void la_mac_cvbuf_release(void *cvPixelBuffer) {
    if (cvPixelBuffer) {
        CVPixelBufferRelease((CVPixelBufferRef)cvPixelBuffer);
    }
}

/* --- Optional bundled libletsassist_video.dylib for software codecs --- */

typedef struct {
    void *dl;
    int (*open_sw)(uint32_t codec, void *unused, uint32_t w, uint32_t h,
                   uint32_t fn, uint32_t fd, uint32_t rate,
                   void **out, char *err, uint32_t cap);
    int (*send_bgra)(void *p, const uint8_t *pixels, uint64_t bytes, uint32_t stride, int64_t pts, uint32_t key);
    int (*send_nv12)(void *p, const uint8_t *pixels, uint64_t bytes, uint32_t stride, int64_t pts, uint32_t key);
    int (*receive)(void *p, const uint8_t **data, uint32_t *bytes, int64_t *pts, uint32_t *key);
    int (*bitrate)(void *p, uint32_t rate);
    void (*close_enc)(void *p);
    uint32_t (*sw_codecs)(void);
    int (*open_dec)(uint32_t codec, uint32_t width, uint32_t height, uint32_t prefer_hw,
                    void **out, char *error, uint32_t capacity);
    int (*send_dec)(void *p, const uint8_t *data, uint32_t bytes, int64_t pts);
    int (*receive_dec)(void *p, uint8_t **pixels, uint32_t *width, uint32_t *height,
                       uint32_t *stride, int64_t *pts, uint32_t *hardware);
    const char *(*error_dec)(void *p);
    void (*close_dec)(void *p);
} LADylibVideo;

static LADylibVideo g_video_dylib;
static pthread_once_t g_video_dylib_once = PTHREAD_ONCE_INIT;

static bool has_software_decoder(const LADylibVideo *video) {
    return video->open_dec && video->send_dec && video->receive_dec &&
           video->error_dec && video->close_dec;
}

static void init_video_dylib(void) {
    char exePath[2048];
    uint32_t sz = sizeof(exePath);
    const char *candidates[4] = {
        NULL,
        "@executable_path/../Frameworks/libletsassist_video.dylib",
        "@loader_path/../Frameworks/libletsassist_video.dylib",
        "libletsassist_video.dylib"
    };
    char siblingBuf[2048];
    if (_NSGetExecutablePath(exePath, &sz) == 0) {
        char *slash = strrchr(exePath, '/');
        if (slash) {
            *slash = '\0';
            snprintf(siblingBuf, sizeof(siblingBuf), "%s/../Frameworks/libletsassist_video.dylib", exePath);
            candidates[0] = siblingBuf;
        }
    }
    for (int i = 0; i < 4; i++) {
        if (!candidates[i]) continue;
        void *dl = dlopen(candidates[i], RTLD_LAZY | RTLD_LOCAL);
        if (!dl) continue;
        LADylibVideo video = {
            .dl = dl,
            .open_sw = dlsym(dl, "la_ffmpeg_open_software_codec"),
            .send_bgra = dlsym(dl, "la_ffmpeg_send"),
            .send_nv12 = dlsym(dl, "la_ffmpeg_send_nv12"),
            .receive = dlsym(dl, "la_ffmpeg_receive"),
            .bitrate = dlsym(dl, "la_ffmpeg_bitrate"),
            .close_enc = dlsym(dl, "la_ffmpeg_close"),
            .sw_codecs = dlsym(dl, "la_ffmpeg_software_codecs"),
            .open_dec = dlsym(dl, "la_mac_video_open"),
            .send_dec = dlsym(dl, "la_mac_video_send"),
            .receive_dec = dlsym(dl, "la_mac_video_receive"),
            .error_dec = dlsym(dl, "la_mac_video_error"),
            .close_dec = dlsym(dl, "la_mac_video_close"),
        };
        if (has_software_decoder(&video)) {
            if (g_video_dylib.dl) dlclose(g_video_dylib.dl);
            g_video_dylib = video;
            return;
        }
        /* Keep an encoder-only runtime if no candidate supplies the decoder. */
        if (video.open_sw && !g_video_dylib.dl) g_video_dylib = video;
        else dlclose(dl);
    }
}

int la_mac_sw_decoder_open(uint32_t codec, uint32_t width, uint32_t height,
                           void **out, char *error, uint32_t capacity) {
    pthread_once(&g_video_dylib_once, init_video_dylib);
    *out = NULL;
    if (!has_software_decoder(&g_video_dylib)) {
        snprintf(error, capacity, "Bundled FFmpeg decoder is unavailable");
        return -1;
    }
    return g_video_dylib.open_dec(codec, width, height, 0, out, error, capacity);
}

int la_mac_sw_decoder_send(void *decoder, const uint8_t *data, uint32_t bytes, int64_t pts) {
    return g_video_dylib.send_dec(decoder, data, bytes, pts);
}

int la_mac_sw_decoder_receive(void *decoder, uint8_t **pixels, uint32_t *width,
                              uint32_t *height, uint32_t *stride, int64_t *pts) {
    uint32_t hardware = 0;
    return g_video_dylib.receive_dec(decoder, pixels, width, height, stride, pts, &hardware);
}

const char *la_mac_sw_decoder_error(void *decoder) {
    return g_video_dylib.error_dec(decoder);
}

void la_mac_sw_decoder_close(void *decoder) {
    g_video_dylib.close_dec(decoder);
}

/* --- Native Apple VideoToolbox Annex-B Encoder & Decoder --- */

typedef struct {
    int64_t pts_ms;
    CMSampleBufferRef sample;
    OSStatus status;
    bool done;
} LAVTSubmission;

typedef struct {
    int use_dylib_sw;
    void *dylib_handle;

    VTCompressionSessionRef session;
    uint32_t codec; /* 0 = H.264, 1 = HEVC */
    uint32_t width;
    uint32_t height;
    int is_hw;

    uint8_t *out_buf;
    size_t out_cap;
    uint32_t out_len;
    int out_key;
    OSStatus cb_status;

    pthread_mutex_t output_lock;
    uintptr_t ready_handle;
    LAVTSubmission pending[LA_VT_MAX_PENDING];
    unsigned head, count;

    uint8_t *nv12_pack;
    size_t nv12_pack_cap;
} LAVTEncoder;

static int append_bytes(LAVTEncoder *e, const uint8_t *src, size_t len) {
    if (e->out_len + len > e->out_cap) {
        size_t next = e->out_cap ? e->out_cap * 2 : 262144;
        while (next < e->out_len + len) next *= 2;
        uint8_t *nb = (uint8_t *)realloc(e->out_buf, next);
        if (!nb) return -1;
        e->out_buf = nb;
        e->out_cap = next;
    }
    memcpy(e->out_buf + e->out_len, src, len);
    e->out_len += (uint32_t)len;
    return 0;
}

static void pack_vt_sample(LAVTEncoder *e, CMSampleBufferRef sampleBuffer) {
    static const uint8_t start_code[4] = {0x00, 0x00, 0x00, 0x01};
    BOOL isKey = YES;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, false);
    if (attachments && CFArrayGetCount(attachments) > 0) {
        CFDictionaryRef dict = (CFDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
        if (CFDictionaryContainsKey(dict, kCMSampleAttachmentKey_NotSync)) {
            CFBooleanRef notSync = (CFBooleanRef)CFDictionaryGetValue(dict, kCMSampleAttachmentKey_NotSync);
            if (notSync && CFBooleanGetValue(notSync)) {
                isKey = NO;
            }
        }
    }
    e->out_key = isKey ? 1 : 0;

    CMFormatDescriptionRef fmt = CMSampleBufferGetFormatDescription(sampleBuffer);
    int naluHeaderLen = 4;
    if (fmt) {
        size_t paramCount = 0;
        if (e->codec == 0) {
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, 0, NULL, NULL, &paramCount, &naluHeaderLen);
            if (isKey) {
                for (size_t i = 0; i < paramCount; i++) {
                    const uint8_t *ps = NULL;
                    size_t psLen = 0;
                    if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, i, &ps, &psLen, NULL, NULL) == noErr && ps && psLen > 0) {
                        append_bytes(e, start_code, 4);
                        append_bytes(e, ps, psLen);
                    }
                }
            }
        } else {
            CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fmt, 0, NULL, NULL, &paramCount, &naluHeaderLen);
            if (isKey) {
                for (size_t i = 0; i < paramCount; i++) {
                    const uint8_t *ps = NULL;
                    size_t psLen = 0;
                    if (CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fmt, i, &ps, &psLen, NULL, NULL) == noErr && ps && psLen > 0) {
                        append_bytes(e, start_code, 4);
                        append_bytes(e, ps, psLen);
                    }
                }
            }
        }
    }

    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sampleBuffer);
    if (!block) return;
    size_t lengthAtOffset = 0;
    size_t totalLen = 0;
    char *dataPtr = NULL;
    uint8_t *contiguousCopy = NULL;
    if (CMBlockBufferGetDataPointer(block, 0, &lengthAtOffset, &totalLen, &dataPtr) != kCMBlockBufferNoErr || totalLen == 0) {
        return;
    }
    const uint8_t *bytes = (const uint8_t *)dataPtr;
    if (!dataPtr || lengthAtOffset < totalLen) {
        contiguousCopy = (uint8_t *)malloc(totalLen);
        if (!contiguousCopy) return;
        if (CMBlockBufferCopyDataBytes(block, 0, totalLen, contiguousCopy) != kCMBlockBufferNoErr) {
            free(contiguousCopy);
            return;
        }
        bytes = contiguousCopy;
    }

    size_t offset = 0;
    while (offset + (size_t)naluHeaderLen <= totalLen) {
        uint32_t naluLen = 0;
        for (int b = 0; b < naluHeaderLen; b++) {
            naluLen = (naluLen << 8) | bytes[offset + b];
        }
        offset += (size_t)naluHeaderLen;
        if (naluLen == 0 || offset + naluLen > totalLen) break;
        append_bytes(e, start_code, 4);
        append_bytes(e, bytes + offset, naluLen);
        offset += naluLen;
    }
    free(contiguousCopy);
}

extern void letsAssistEncoderOutputReady(uintptr_t handle);

static void vt_compression_callback(void *outputCallbackRefCon,
                                    void *sourceFrameRefCon,
                                    OSStatus status,
                                    VTEncodeInfoFlags infoFlags,
                                    CMSampleBufferRef sampleBuffer) {
    LAVTEncoder *e = (LAVTEncoder *)outputCallbackRefCon;
    bool ready = sampleBuffer && CMSampleBufferDataIsReady(sampleBuffer);
    if (!sourceFrameRefCon) {
        e->cb_status = status;
        if (status == noErr && ready) pack_vt_sample(e, sampleBuffer);
        return;
    }

    int64_t pts = (int64_t)((uintptr_t)sourceFrameRefCon - 1);
    pthread_mutex_lock(&e->output_lock);
    for (unsigned i = 0; i < e->count; ++i) {
        LAVTSubmission *slot = &e->pending[(e->head + i) % LA_VT_MAX_PENDING];
        if (slot->pts_ms != pts || slot->done) continue;
        slot->status = status;
        if (status == noErr && ready) {
            slot->sample = (CMSampleBufferRef)CFRetain(sampleBuffer);
        } else if (status == noErr && !(infoFlags & kVTEncodeInfo_FrameDropped)) {
            slot->status = -1;
        }
        slot->done = true;
        if (e->ready_handle) letsAssistEncoderOutputReady(e->ready_handle);
        break;
    }
    pthread_mutex_unlock(&e->output_lock);
}

int la_vt_probe_codec(uint32_t codec, int *outHWDecode, int *outSWFallback) {
    pthread_once(&g_video_dylib_once, init_video_dylib);
    CMVideoCodecType ct = (codec == 1) ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264;
    if (outHWDecode) {
        *outHWDecode = VTIsHardwareDecodeSupported(ct) ? 1 : 0;
    }
    if (outSWFallback) {
        if (codec == 0 && g_video_dylib.sw_codecs && g_video_dylib.sw_codecs()) {
            *outSWFallback = 1;
        } else {
            /* VideoToolbox also supports software encoding/decoding on Apple Silicon & Intel */
            *outSWFallback = 1;
        }
    }
    return 1;
}

static OSStatus apply_vt_bitrate(VTCompressionSessionRef s, uint32_t bitrateBps) {
    if (!s || bitrateBps == 0) return -1;
    int64_t avg = (int64_t)bitrateBps;
    CFNumberRef avgNum = CFNumberCreate(NULL, kCFNumberSInt64Type, &avg);
    if (!avgNum) return -1;
    OSStatus st = VTSessionSetProperty(s, kVTCompressionPropertyKey_AverageBitRate, avgNum);
    CFRelease(avgNum);
    return st;
}

void *la_vt_enc_open(uint32_t codec, int forceSoftware, uint32_t width, uint32_t height,
                     uint32_t fps, uint32_t bitrateBps, int *outIsHW, char *errBuf, uint32_t errCap) {
    pthread_once(&g_video_dylib_once, init_video_dylib);
    LAVTEncoder *e = (LAVTEncoder *)calloc(1, sizeof(LAVTEncoder));
    if (!e) return NULL;
    if (pthread_mutex_init(&e->output_lock, NULL) != 0) {
        free(e);
        return NULL;
    }
    e->codec = codec;
    e->width = width;
    e->height = height;

    /* Prefer bundled libx264 when H.264 software fallback is explicitly requested and dylib is loaded */
    if (forceSoftware && codec == 0 && g_video_dylib.open_sw) {
        void *dh = NULL;
        if (g_video_dylib.open_sw(0, NULL, width, height, fps ? fps : 30, 1, bitrateBps, &dh, errBuf, errCap) == 0 && dh) {
            e->use_dylib_sw = 1;
            e->dylib_handle = dh;
            e->is_hw = 0;
            if (outIsHW) *outIsHW = 0;
            return e;
        }
    }

    CMVideoCodecType ct = (codec == 1) ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264;
    CFMutableDictionaryRef spec = CFDictionaryCreateMutable(NULL, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (forceSoftware) {
        CFDictionarySetValue(spec, kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder, kCFBooleanFalse);
    } else {
        CFDictionarySetValue(spec, kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder, kCFBooleanTrue);
        CFDictionarySetValue(spec, kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder, kCFBooleanTrue);
    }

    int32_t pixFmt = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    int32_t w32 = (int32_t)width, h32 = (int32_t)height;
    CFNumberRef pfNum = CFNumberCreate(NULL, kCFNumberSInt32Type, &pixFmt);
    CFNumberRef wNum = CFNumberCreate(NULL, kCFNumberSInt32Type, &w32);
    CFNumberRef hNum = CFNumberCreate(NULL, kCFNumberSInt32Type, &h32);
    const void *srcKeys[3] = { kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferWidthKey, kCVPixelBufferHeightKey };
    const void *srcVals[3] = { pfNum, wNum, hNum };
    CFDictionaryRef srcAttrs = CFDictionaryCreate(NULL, srcKeys, srcVals, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(pfNum);
    CFRelease(wNum);
    CFRelease(hNum);

    VTCompressionSessionRef session = NULL;
    OSStatus st = VTCompressionSessionCreate(NULL, (int32_t)width, (int32_t)height, ct,
                                             spec, srcAttrs, NULL, vt_compression_callback, e, &session);
    CFRelease(srcAttrs);
    CFRelease(spec);
    if (st != noErr || !session) {
        if (errBuf && errCap) snprintf(errBuf, errCap, "VTCompressionSessionCreate failed (%d)", (int)st);
        pthread_mutex_destroy(&e->output_lock);
        free(e);
        return NULL;
    }

    VTSessionSetProperty(session, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
    VTSessionSetProperty(session, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);
    VTSessionSetProperty(session, kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue);
    if (codec == 0) {
        if (VTSessionSetProperty(session, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel) != noErr) {
            VTSessionSetProperty(session, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_AutoLevel);
        }
    } else {
        VTSessionSetProperty(session, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_HEVC_Main_AutoLevel);
    }

    int32_t expectedFps = (int32_t)(fps ? fps : 30);
    CFNumberRef fpsNum = CFNumberCreate(NULL, kCFNumberSInt32Type, &expectedFps);
    if (fpsNum) {
        VTSessionSetProperty(session, kVTCompressionPropertyKey_ExpectedFrameRate, fpsNum);
        CFRelease(fpsNum);
    }

    /* Infinite GOP: keyframes are requested explicitly by the pipeline rather than on a fixed cadence. */
    int32_t maxKeyInterval = INT32_MAX;
    CFNumberRef keyInt = CFNumberCreate(NULL, kCFNumberSInt32Type, &maxKeyInterval);
    if (keyInt) {
        VTSessionSetProperty(session, kVTCompressionPropertyKey_MaxKeyFrameInterval, keyInt);
        CFRelease(keyInt);
    }

    VTSessionSetProperty(session, kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2);
    VTSessionSetProperty(session, kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_sRGB);
    VTSessionSetProperty(session, kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_601_4);

    apply_vt_bitrate(session, bitrateBps);
    VTCompressionSessionPrepareToEncodeFrames(session);

    CFBooleanRef hwVal = NULL;
    int isHW = (!forceSoftware) ? 1 : 0;
    if (VTSessionCopyProperty(session, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, NULL, (void *)&hwVal) == noErr && hwVal) {
        isHW = CFBooleanGetValue(hwVal) ? 1 : 0;
        CFRelease(hwVal);
    }
    if (!forceSoftware && !isHW) {
        if (errBuf && errCap) snprintf(errBuf, errCap, "VideoToolbox hardware encoder unavailable");
        VTCompressionSessionInvalidate(session);
        CFRelease(session);
        pthread_mutex_destroy(&e->output_lock);
        free(e);
        return NULL;
    }

    e->session = session;
    e->is_hw = isHW;
    if (outIsHW) *outIsHW = isHW;
    return e;
}

int la_vt_enc_set_bitrate(void *enc, uint32_t bitrateBps) {
    if (!enc) return -1;
    LAVTEncoder *e = (LAVTEncoder *)enc;
    if (e->use_dylib_sw && g_video_dylib.bitrate) {
        return g_video_dylib.bitrate(e->dylib_handle, bitrateBps);
    }
    if (!e->session) return -1;
    return apply_vt_bitrate(e->session, bitrateBps) == noErr ? 0 : -1;
}

void la_vt_enc_output_notify(void *enc, uintptr_t ready_handle) {
    LAVTEncoder *e = enc;
    pthread_mutex_lock(&e->output_lock);
    e->ready_handle = ready_handle;
    pthread_mutex_unlock(&e->output_lock);
}

unsigned la_vt_enc_pending(void *enc) {
    LAVTEncoder *e = enc;
    return e->count;
}

int la_vt_enc_complete_pending(void *enc, int oldest_only) {
    LAVTEncoder *e = enc;
    if (!e->count) return noErr;
    CMTime until = oldest_only ? CMTimeMake(e->pending[e->head].pts_ms, 1000) : kCMTimeInvalid;
    return VTCompressionSessionCompleteFrames(e->session, until);
}

int la_vt_enc_receive(void *enc, uint8_t **data, uint32_t *len, int *key, int64_t *pts,
                      char *error, uint32_t capacity) {
    LAVTEncoder *e = enc;
    for (;;) {
        pthread_mutex_lock(&e->output_lock);
        if (!e->count || !e->pending[e->head].done) {
            pthread_mutex_unlock(&e->output_lock);
            return 1;
        }
        LAVTSubmission output = e->pending[e->head];
        e->pending[e->head] = (LAVTSubmission){0};
        e->head = (e->head + 1) % LA_VT_MAX_PENDING;
        e->count--;
        pthread_mutex_unlock(&e->output_lock);
        if (output.status != noErr) {
            snprintf(error, capacity, "VideoToolbox output failed (%d)", (int)output.status);
            return -1;
        }
        if (!output.sample) continue; /* VideoToolbox dropped this frame. */

        e->out_len = 0;
        e->out_key = 0;
        pack_vt_sample(e, output.sample);
        CFRelease(output.sample);
        if (!e->out_len) {
            snprintf(error, capacity, "VideoToolbox produced an empty frame");
            return -1;
        }
        *data = e->out_buf;
        *len = e->out_len;
        *key = e->out_key;
        *pts = output.pts_ms;
        return 0;
    }
}

static int encode_cvpixelbuffer_internal(LAVTEncoder *e, CVPixelBufferRef pb, int64_t ptsMs, int forceKey,
                                         uint8_t **outData, uint32_t *outLen, int *outKeyFrame,
                                         char *errBuf, uint32_t errCap) {
    bool async = e->ready_handle != 0;
    LAVTSubmission *slot = NULL;
    if (async) {
        pthread_mutex_lock(&e->output_lock);
        if (e->count == LA_VT_MAX_PENDING) {
            pthread_mutex_unlock(&e->output_lock);
            snprintf(errBuf, errCap, "VideoToolbox input queue is full");
            return -1;
        }
        slot = &e->pending[(e->head + e->count++) % LA_VT_MAX_PENDING];
        *slot = (LAVTSubmission){.pts_ms = ptsMs};
        pthread_mutex_unlock(&e->output_lock);
    }
    e->out_len = 0;
    e->out_key = 0;
    e->cb_status = noErr;

    CFMutableDictionaryRef frameProps = NULL;
    if (forceKey) {
        frameProps = CFDictionaryCreateMutable(NULL, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFDictionarySetValue(frameProps, kVTEncodeFrameOptionKey_ForceKeyFrame, kCFBooleanTrue);
    }
    CMTime pts = CMTimeMake(ptsMs, 1000);
    VTEncodeInfoFlags flags = 0;
    // Timestamp tokens survive late callbacks without referring to a reused
    // slot. NULL identifies the existing synchronous path.
    void *frame_ref = async ? (void *)((uintptr_t)ptsMs + 1) : NULL;
    OSStatus st = VTCompressionSessionEncodeFrame(e->session, pb, pts, kCMTimeInvalid, frameProps, frame_ref, &flags);
    if (frameProps) CFRelease(frameProps);
    if (async) {
        if (st != noErr || (flags & kVTEncodeInfo_FrameDropped)) {
            pthread_mutex_lock(&e->output_lock);
            if (st != noErr) {
                if (slot->sample) CFRelease(slot->sample);
                *slot = (LAVTSubmission){0};
                e->count--;
            } else {
                slot->done = true;
            }
            pthread_mutex_unlock(&e->output_lock);
        }
        if (st == noErr) return 1;
        snprintf(errBuf, errCap, "VideoToolbox submission failed (%d)", (int)st);
        return -1;
    }
    if (st == noErr) {
        st = VTCompressionSessionCompleteFrames(e->session, pts);
    }
    if (st != noErr || e->cb_status != noErr) {
        if (errBuf && errCap) snprintf(errBuf, errCap, "VTEncodeFrame failed (%d/%d)", (int)st, (int)e->cb_status);
        return -1;
    }
    *outData = e->out_buf;
    *outLen = e->out_len;
    *outKeyFrame = e->out_key;
    return e->out_len > 0 ? 0 : 1;
}

int la_vt_enc_encode_surface(void *enc, void *surface, int64_t ptsMs, int forceKey,
                            uint8_t **outData, uint32_t *outLen, int *outKeyFrame,
                            char *errBuf, uint32_t errCap) {
    LAVTEncoder *e = enc;
    CVPixelBufferRef pb = surface;
    if (!e || !pb || CVPixelBufferGetWidth(pb) != e->width || CVPixelBufferGetHeight(pb) != e->height) {
        if (errBuf && errCap) snprintf(errBuf, errCap, "capture surface dimensions do not match the encoder");
        return -1;
    }
    if (e->use_dylib_sw) {
        OSType pf = CVPixelBufferGetPixelFormatType(pb);
        if (g_video_dylib.send_nv12 && g_video_dylib.receive &&
            CVPixelBufferGetPlaneCount(pb) >= 2 &&
            (pf == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
             pf == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)) {
            if (CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly) == kCVReturnSuccess) {
                const uint8_t *yPlane = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
                size_t yStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
                const uint8_t *uvPlane = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1);
                size_t uvStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
                if (yPlane && uvPlane && yStride >= e->width && uvStride >= e->width) {
                    int rc = la_vt_enc_encode_nv12(e, yPlane, (int)yStride, uvPlane, (int)uvStride,
                                                   e->width, e->height, ptsMs, forceKey,
                                                   outData, outLen, outKeyFrame, errBuf, errCap);
                    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
                    return rc;
                }
                CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
            }
        }
        return 2;
    }
    return encode_cvpixelbuffer_internal(e, pb, ptsMs, forceKey, outData, outLen, outKeyFrame, errBuf, errCap);
}

int la_vt_enc_encode_nv12(void *enc, const uint8_t *yPlane, int yStride,
                          const uint8_t *uvPlane, int uvStride,
                          uint32_t width, uint32_t height, int64_t ptsMs, int forceKey,
                          uint8_t **outData, uint32_t *outLen, int *outKeyFrame,
                          char *errBuf, uint32_t errCap) {
    if (!enc || !yPlane || !uvPlane) return -1;
    LAVTEncoder *e = (LAVTEncoder *)enc;
    if (e->use_dylib_sw && g_video_dylib.send_nv12 && g_video_dylib.receive) {
        uint32_t uvH = (height + 1) / 2;
        size_t packed = (size_t)width * (height + uvH);
        if (e->nv12_pack_cap < packed) {
            uint8_t *nb = (uint8_t *)realloc(e->nv12_pack, packed);
            if (!nb) return -1;
            e->nv12_pack = nb;
            e->nv12_pack_cap = packed;
        }
        for (uint32_t r = 0; r < height; r++) memcpy(e->nv12_pack + (size_t)r * width, yPlane + (size_t)r * yStride, width);
        for (uint32_t r = 0; r < uvH; r++) memcpy(e->nv12_pack + (size_t)(height + r) * width, uvPlane + (size_t)r * uvStride, width);
        if (g_video_dylib.send_nv12(e->dylib_handle, e->nv12_pack, packed, width, ptsMs, forceKey ? 1 : 0) < 0) return -1;
        const uint8_t *pkt = NULL; uint32_t pktBytes = 0, pktKey = 0; int64_t pktPts = 0;
        int rc = g_video_dylib.receive(e->dylib_handle, &pkt, &pktBytes, &pktPts, &pktKey);
        if (rc < 0) return -1;
        if (rc > 0 || pktBytes == 0) return 1;
        e->out_len = 0;
        append_bytes(e, pkt, pktBytes);
        *outData = e->out_buf; *outLen = e->out_len; *outKeyFrame = (int)pktKey;
        return 0;
    }

    CVPixelBufferRef pb = NULL;
    CVPixelBufferPoolRef pool = VTCompressionSessionGetPixelBufferPool(e->session);
    if (pool) {
        CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pb);
    }
    if (!pb) {
        CFDictionaryRef emptyIOSurf = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *keys[1] = { kCVPixelBufferIOSurfacePropertiesKey };
        const void *vals[1] = { emptyIOSurf };
        CFDictionaryRef attrs = CFDictionaryCreate(NULL, keys, vals, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFRelease(emptyIOSurf);
        CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs, &pb);
        CFRelease(attrs);
    }
    if (!pb) {
        if (CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, NULL, &pb) != kCVReturnSuccess || !pb) {
            return -1;
        }
    }
    CVPixelBufferLockBaseAddress(pb, 0);
    uint8_t *dstY = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
    size_t dstYStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    uint8_t *dstUV = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1);
    size_t dstUVStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
    for (uint32_t r = 0; r < height; r++) {
        memcpy(dstY + (size_t)r * dstYStride, yPlane + (size_t)r * yStride, width);
    }
    uint32_t uvH = (height + 1) / 2;
    for (uint32_t r = 0; r < uvH; r++) {
        memcpy(dstUV + (size_t)r * dstUVStride, uvPlane + (size_t)r * uvStride, width);
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);

    int rc = encode_cvpixelbuffer_internal(e, pb, ptsMs, forceKey, outData, outLen, outKeyFrame, errBuf, errCap);
    CVPixelBufferRelease(pb);
    return rc;
}

int la_vt_enc_encode_bgra(void *enc, const uint8_t *bgra, int stride,
                          uint32_t width, uint32_t height, int64_t ptsMs, int forceKey,
                          uint8_t **outData, uint32_t *outLen, int *outKeyFrame,
                          char *errBuf, uint32_t errCap) {
    if (!enc || !bgra) return -1;
    LAVTEncoder *e = (LAVTEncoder *)enc;
    if (e->use_dylib_sw && g_video_dylib.send_bgra && g_video_dylib.receive) {
        uint64_t bytes = (uint64_t)(height - 1) * (uint32_t)stride + (uint64_t)width * 4;
        if (g_video_dylib.send_bgra(e->dylib_handle, bgra, bytes, (uint32_t)stride, ptsMs, forceKey ? 1 : 0) < 0) return -1;
        const uint8_t *pkt = NULL; uint32_t pktBytes = 0, pktKey = 0; int64_t pktPts = 0;
        int rc = g_video_dylib.receive(e->dylib_handle, &pkt, &pktBytes, &pktPts, &pktKey);
        if (rc < 0) return -1;
        if (rc > 0 || pktBytes == 0) return 1;
        e->out_len = 0;
        append_bytes(e, pkt, pktBytes);
        *outData = e->out_buf; *outLen = e->out_len; *outKeyFrame = (int)pktKey;
        return 0;
    }

    CVPixelBufferRef pb = NULL;
    CFDictionaryRef emptyIOSurf = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *keys[1] = { kCVPixelBufferIOSurfacePropertiesKey };
    const void *vals[1] = { emptyIOSurf };
    CFDictionaryRef attrs = CFDictionaryCreate(NULL, keys, vals, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(emptyIOSurf);
    CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_32BGRA, attrs, &pb);
    CFRelease(attrs);
    if (!pb) {
        if (CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_32BGRA, NULL, &pb) != kCVReturnSuccess || !pb) {
            return -1;
        }
    }
    CVPixelBufferLockBaseAddress(pb, 0);
    uint8_t *dst = (uint8_t *)CVPixelBufferGetBaseAddress(pb);
    size_t dstStride = CVPixelBufferGetBytesPerRow(pb);
    for (uint32_t r = 0; r < height; r++) {
        memcpy(dst + (size_t)r * dstStride, bgra + (size_t)r * stride, (size_t)width * 4);
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);

    int rc = encode_cvpixelbuffer_internal(e, pb, ptsMs, forceKey, outData, outLen, outKeyFrame, errBuf, errCap);
    CVPixelBufferRelease(pb);
    return rc;
}

void la_vt_enc_close(void *enc) {
    if (!enc) return;
    LAVTEncoder *e = (LAVTEncoder *)enc;
    if (e->use_dylib_sw && e->dylib_handle && g_video_dylib.close_enc) {
        g_video_dylib.close_enc(e->dylib_handle);
    }
    if (e->session) {
        la_vt_enc_output_notify(e, 0);
        la_vt_enc_complete_pending(e, 0);
        VTCompressionSessionInvalidate(e->session);
        CFRelease(e->session);
    }
    for (unsigned i = 0; i < LA_VT_MAX_PENDING; ++i) {
        if (e->pending[i].sample) CFRelease(e->pending[i].sample);
    }
    pthread_mutex_destroy(&e->output_lock);
    free(e->out_buf);
    free(e->nv12_pack);
    free(e);
}

int la_vt_probe_encode_hw(uint32_t codec) {
    uint32_t w = (codec == 1) ? 640 : 320;
    uint32_t h = (codec == 1) ? 360 : 240;
    uint32_t bitrate = (codec == 1) ? 2000000 : 1500000;
    int isHW = 0;
    char errBuf[256] = {0};
    void *enc = la_vt_enc_open(codec, 0, w, h, 30, bitrate, &isHW, errBuf, sizeof(errBuf));
    if (!enc) return 0;
    if (!isHW) {
        la_vt_enc_close(enc);
        return 0;
    }

    size_t ySize = (size_t)w * h;
    size_t uvSize = (size_t)w * ((h + 1) / 2);
    uint8_t *yPlane = (uint8_t *)malloc(ySize);
    uint8_t *uvPlane = (uint8_t *)malloc(uvSize);
    if (!yPlane || !uvPlane) {
        free(yPlane);
        free(uvPlane);
        la_vt_enc_close(enc);
        return 0;
    }
    memset(yPlane, 16, ySize);
    memset(uvPlane, 128, uvSize);

    uint8_t *outData = NULL;
    uint32_t outLen = 0;
    int outKey = 0;
    int rc = la_vt_enc_encode_nv12(enc, yPlane, (int)w, uvPlane, (int)w, w, h, 0, 1,
                                   &outData, &outLen, &outKey, errBuf, sizeof(errBuf));
    int ok = (rc == 0 && outData != NULL && outLen > 0 && outKey != 0) ? 1 : 0;
    free(yPlane);
    free(uvPlane);
    la_vt_enc_close(enc);
    return ok;
}

/* --- Native VideoToolbox Annex-B Decoder --- */

typedef struct {
    uint32_t codec; /* 0 = H.264, 1 = HEVC */
    int prefer_hw;
    int is_hw;

    CMVideoFormatDescriptionRef fmt;
    VTDecompressionSessionRef session;

    uint8_t *vps; size_t vps_len;
    uint8_t *sps; size_t sps_len;
    uint8_t *pps; size_t pps_len;

    uint8_t *avcc_buf;
    size_t avcc_cap;

    CVPixelBufferRef decoded_pb;
    OSStatus cb_status;
} LAVTDecoder;

static void vt_decompression_callback(void *decompressionOutputRefCon,
                                      void *sourceFrameRefCon,
                                      OSStatus status,
                                      VTDecodeInfoFlags infoFlags,
                                      CVImageBufferRef imageBuffer,
                                      CMTime presentationTimeStamp,
                                      CMTime presentationDuration) {
    (void)sourceFrameRefCon;
    (void)infoFlags;
    (void)presentationTimeStamp;
    (void)presentationDuration;
    LAVTDecoder *d = (LAVTDecoder *)decompressionOutputRefCon;
    d->cb_status = status;
    if (status == noErr && imageBuffer) {
        if (d->decoded_pb) CVPixelBufferRelease(d->decoded_pb);
        d->decoded_pb = CVPixelBufferRetain(imageBuffer);
    }
}

static void save_param_set(uint8_t **slot, size_t *slotLen, const uint8_t *src, size_t len, int *changed) {
    if (*slot && *slotLen == len && memcmp(*slot, src, len) == 0) return;
    uint8_t *nb = (uint8_t *)realloc(*slot, len);
    if (!nb) return;
    memcpy(nb, src, len);
    *slot = nb;
    *slotLen = len;
    *changed = 1;
}

static int rebuild_vt_decompression_session(LAVTDecoder *d, char *errBuf, uint32_t errCap) {
    CMVideoFormatDescriptionRef newFmt = NULL;
    OSStatus st = noErr;
    if (d->codec == 0) {
        if (!d->sps || !d->pps) return -1;
        const uint8_t *ptrs[2] = { d->sps, d->pps };
        const size_t sizes[2] = { d->sps_len, d->pps_len };
        st = CMVideoFormatDescriptionCreateFromH264ParameterSets(NULL, 2, ptrs, sizes, 4, &newFmt);
    } else {
        if (!d->vps || !d->sps || !d->pps) return -1;
        const uint8_t *ptrs[3] = { d->vps, d->sps, d->pps };
        const size_t sizes[3] = { d->vps_len, d->sps_len, d->pps_len };
        st = CMVideoFormatDescriptionCreateFromHEVCParameterSets(NULL, 3, ptrs, sizes, 4, NULL, &newFmt);
    }
    if (st != noErr || !newFmt) {
        if (errBuf && errCap) snprintf(errBuf, errCap, "FormatDescriptionCreate failed (%d)", (int)st);
        return -1;
    }
    if (d->session && d->fmt && VTDecompressionSessionCanAcceptFormatDescription(d->session, newFmt)) {
        CFRelease(d->fmt);
        d->fmt = newFmt;
        return 0;
    }
    if (d->session) {
        VTDecompressionSessionInvalidate(d->session);
        CFRelease(d->session);
        d->session = NULL;
    }
    if (d->fmt) CFRelease(d->fmt);
    d->fmt = newFmt;

    CFMutableDictionaryRef spec = CFDictionaryCreateMutable(NULL, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(spec, kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder,
                         d->prefer_hw ? kCFBooleanTrue : kCFBooleanFalse);

    int32_t pixFmt = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    CFNumberRef pfNum = CFNumberCreate(NULL, kCFNumberSInt32Type, &pixFmt);
    CFDictionaryRef emptyIOSurf = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *attrKeys[2] = { kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferIOSurfacePropertiesKey };
    const void *attrVals[2] = { pfNum, emptyIOSurf };
    CFDictionaryRef destAttrs = CFDictionaryCreate(NULL, attrKeys, attrVals, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(pfNum);
    CFRelease(emptyIOSurf);

    VTDecompressionOutputCallbackRecord cb = { vt_decompression_callback, d };
    st = VTDecompressionSessionCreate(NULL, d->fmt, spec, destAttrs, &cb, &d->session);
    CFRelease(destAttrs);
    if (st != noErr || !d->session) {
        /* Fallback without IOSurface dictionary if running inside a headless sandbox */
        CFNumberRef pfNum2 = CFNumberCreate(NULL, kCFNumberSInt32Type, &pixFmt);
        const void *fbKeys[1] = { kCVPixelBufferPixelFormatTypeKey };
        const void *fbVals[1] = { pfNum2 };
        CFDictionaryRef fbAttrs = CFDictionaryCreate(NULL, fbKeys, fbVals, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFRelease(pfNum2);
        st = VTDecompressionSessionCreate(NULL, d->fmt, spec, fbAttrs, &cb, &d->session);
        CFRelease(fbAttrs);
    }
    CFRelease(spec);
    if (st != noErr || !d->session) {
        if (errBuf && errCap) snprintf(errBuf, errCap, "VTDecompressionSessionCreate failed (%d)", (int)st);
        return -1;
    }

    VTSessionSetProperty(d->session, kVTDecompressionPropertyKey_RealTime, kCFBooleanTrue);
    CFBooleanRef hwVal = NULL;
    d->is_hw = d->prefer_hw ? 1 : 0;
    if (VTSessionCopyProperty(d->session, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, (void *)&hwVal) == noErr && hwVal) {
        d->is_hw = CFBooleanGetValue(hwVal) ? 1 : 0;
        CFRelease(hwVal);
    }
    return 0;
}

void *la_vt_dec_open(uint32_t codec, int preferHW, uint32_t width, uint32_t height,
                     int *outIsHW, char *errBuf, uint32_t errCap) {
    (void)width;
    (void)height;
    (void)errBuf;
    (void)errCap;
    LAVTDecoder *d = (LAVTDecoder *)calloc(1, sizeof(LAVTDecoder));
    if (!d) return NULL;
    d->codec = codec;
    d->prefer_hw = preferHW;
    d->is_hw = preferHW ? 1 : 0;
    if (outIsHW) *outIsHW = d->is_hw;
    return d;
}

static const uint8_t *find_start_code(const uint8_t *p, const uint8_t *end, size_t *scLen) {
    while (p + 3 <= end) {
        if (p[0] == 0 && p[1] == 0) {
            if (p[2] == 1) {
                *scLen = 3;
                return p;
            }
            if (p + 4 <= end && p[2] == 0 && p[3] == 1) {
                *scLen = 4;
                return p;
            }
        }
        p++;
    }
    return NULL;
}

int la_vt_dec_decode(void *dec, const uint8_t *annexB, uint32_t len, int64_t ptsMs,
                     void **outCVPixelBuffer, uint32_t *outW, uint32_t *outH,
                     int *outIsHW, char *errBuf, uint32_t errCap) {
    if (!dec || !annexB || len == 0) return -1;
    LAVTDecoder *d = (LAVTDecoder *)dec;

    const uint8_t *end = annexB + len;
    size_t scLen = 0;
    const uint8_t *cur = find_start_code(annexB, end, &scLen);
    if (!cur) return -1;

    int psChanged = 0;
    size_t avccLen = 0;
    if (d->avcc_cap < (size_t)len + 64) {
        uint8_t *nb = (uint8_t *)realloc(d->avcc_buf, (size_t)len + 64);
        if (!nb) return -1;
        d->avcc_buf = nb;
        d->avcc_cap = (size_t)len + 64;
    }

    while (cur < end) {
        const uint8_t *nalStart = cur + scLen;
        size_t nextScLen = 0;
        const uint8_t *next = find_start_code(nalStart, end, &nextScLen);
        const uint8_t *nalEnd = next ? next : end;
        /* Trim trailing zero padding bytes between NALUs */
        while (nalEnd > nalStart && nalEnd[-1] == 0) nalEnd--;
        size_t nalLen = (size_t)(nalEnd - nalStart);

        if (nalLen > 0) {
            int isParamOrNonVCL = 0;
            if (d->codec == 0) {
                uint8_t nalType = nalStart[0] & 0x1F;
                if (nalType == 7) { save_param_set(&d->sps, &d->sps_len, nalStart, nalLen, &psChanged); isParamOrNonVCL = 1; }
                else if (nalType == 8) { save_param_set(&d->pps, &d->pps_len, nalStart, nalLen, &psChanged); isParamOrNonVCL = 1; }
                else if (nalType == 6 || nalType == 9) { isParamOrNonVCL = 1; }
            } else {
                uint8_t nalType = (nalStart[0] >> 1) & 0x3F;
                if (nalType == 32) { save_param_set(&d->vps, &d->vps_len, nalStart, nalLen, &psChanged); isParamOrNonVCL = 1; }
                else if (nalType == 33) { save_param_set(&d->sps, &d->sps_len, nalStart, nalLen, &psChanged); isParamOrNonVCL = 1; }
                else if (nalType == 34) { save_param_set(&d->pps, &d->pps_len, nalStart, nalLen, &psChanged); isParamOrNonVCL = 1; }
                else if (nalType == 35 || nalType == 39 || nalType == 40) { isParamOrNonVCL = 1; }
            }
            if (!isParamOrNonVCL) {
                if (nalLen > (size_t)(16 * 1024 * 1024) || avccLen > (size_t)(16 * 1024 * 1024) - 4 - nalLen) {
                    return -1;
                }
                size_t needed = avccLen + 4 + nalLen;
                if (d->avcc_cap < needed) {
                    size_t newCap = d->avcc_cap ? d->avcc_cap : 64;
                    while (newCap < needed) {
                        newCap = newCap > needed / 2 ? needed + 64 : newCap * 2;
                    }
                    uint8_t *nb = (uint8_t *)realloc(d->avcc_buf, newCap);
                    if (!nb) return -1;
                    d->avcc_buf = nb;
                    d->avcc_cap = newCap;
                }
                d->avcc_buf[avccLen + 0] = (uint8_t)((nalLen >> 24) & 0xFF);
                d->avcc_buf[avccLen + 1] = (uint8_t)((nalLen >> 16) & 0xFF);
                d->avcc_buf[avccLen + 2] = (uint8_t)((nalLen >> 8) & 0xFF);
                d->avcc_buf[avccLen + 3] = (uint8_t)(nalLen & 0xFF);
                memcpy(d->avcc_buf + avccLen + 4, nalStart, nalLen);
                avccLen += 4 + nalLen;
            }
        }
        if (!next) break;
        cur = next;
        scLen = nextScLen;
    }

    if (psChanged || !d->session) {
        if (rebuild_vt_decompression_session(d, errBuf, errCap) != 0) {
            return -1;
        }
    }
    if (avccLen == 0) return 1; /* Parameter sets only */

    if (d->decoded_pb) {
        CVPixelBufferRelease(d->decoded_pb);
        d->decoded_pb = NULL;
    }
    d->cb_status = noErr;

    CMBlockBufferRef block = NULL;
    OSStatus st = CMBlockBufferCreateWithMemoryBlock(NULL, d->avcc_buf, avccLen, kCFAllocatorNull, NULL, 0, avccLen, 0, &block);
    if (st != kCMBlockBufferNoErr || !block) return -1;

    CMSampleTimingInfo timing = { kCMTimeInvalid, CMTimeMake(ptsMs, 1000), kCMTimeInvalid };
    size_t sampleSize = avccLen;
    CMSampleBufferRef sb = NULL;
    st = CMSampleBufferCreateReady(NULL, block, d->fmt, 1, 1, &timing, 1, &sampleSize, &sb);
    CFRelease(block);
    if (st != noErr || !sb) return -1;

    VTDecodeInfoFlags infoFlags = 0;
    st = VTDecompressionSessionDecodeFrame(d->session, sb, 0, NULL, &infoFlags);
    if (st == noErr) {
        VTDecompressionSessionWaitForAsynchronousFrames(d->session);
    }
    CFRelease(sb);

    if (st != noErr || d->cb_status != noErr || !d->decoded_pb) {
        if (errBuf && errCap) snprintf(errBuf, errCap, "VTDecodeFrame failed (%d/%d)", (int)st, (int)d->cb_status);
        return -1;
    }

    CVPixelBufferRef outPB = d->decoded_pb;
    d->decoded_pb = NULL; /* Transfer retained ownership to caller */
    *outCVPixelBuffer = (void *)outPB;
    *outW = (uint32_t)CVPixelBufferGetWidth(outPB);
    *outH = (uint32_t)CVPixelBufferGetHeight(outPB);
    if (outIsHW) *outIsHW = d->is_hw;
    return 0;
}

void la_vt_dec_close(void *dec) {
    if (!dec) return;
    LAVTDecoder *d = (LAVTDecoder *)dec;
    if (d->decoded_pb) CVPixelBufferRelease(d->decoded_pb);
    if (d->session) {
        VTDecompressionSessionInvalidate(d->session);
        CFRelease(d->session);
    }
    if (d->fmt) CFRelease(d->fmt);
    free(d->vps);
    free(d->sps);
    free(d->pps);
    free(d->avcc_buf);
    free(d);
}
