//go:build darwin

#include "../../../native/macos/letsassist_capture.m"

/* Capture closes the notification gate under its own lock before releasing
 * the Go handle. The notification itself only wakes the sender. */
extern void letsAssistCaptureFrameReady(uintptr_t handle);
static void go_capture_ready(void *context) {
    letsAssistCaptureFrameReady((uintptr_t)context);
}
int la_go_capture_notify(void *capture, uintptr_t handle) {
    return la_capture_surface_notify(capture, handle ? go_capture_ready : NULL, (void *)handle);
}

/* Report whether ScreenCaptureKit changed the actual native output dimensions. */
int la_go_capture_resize(void *handle, uint32_t width, uint32_t height,
                         char *error, uint32_t capacity) {
    LACapture *capture = (__bridge LACapture *)handle;
    pthread_mutex_lock(&capture->lock);
    uint32_t previousWidth = capture->targetWidth, previousHeight = capture->targetHeight;
    pthread_mutex_unlock(&capture->lock);
    if (la_capture_surface_size(handle, width, height, error, capacity) != 0) return -1;
    pthread_mutex_lock(&capture->lock);
    int changed = capture->targetWidth != previousWidth || capture->targetHeight != previousHeight;
    pthread_mutex_unlock(&capture->lock);
    return changed;
}
