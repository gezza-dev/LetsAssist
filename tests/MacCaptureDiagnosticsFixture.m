/* Real diagnostics ABI with an empty synthetic source. No capture service,
 * permission request, settings access or pixel readback. Never bundled. */
#define LETSASSIST_CAPTURE_SURFACE_FIXTURE
#define la_capture_open_surface fixture_original_open
#define la_capture_close fixture_original_close
#if defined(LETSASSIST_DIAGNOSTIC_ABSENT)
#define la_capture_diagnostics fixture_hidden_diagnostics
#endif
#define la_input_permission fixture_original_permission
#define la_input_inject fixture_original_inject
#include "../native/macos/letsassist_capture.m"
#undef la_capture_open_surface
#undef la_capture_close
static void *testHandle;
int la_capture_open_surface(uint32_t display,uint32_t fps,int cursor,uint32_t excluded,
    uint32_t maxWidth,uint32_t maxHeight,void **out,char *error,uint32_t capacity) {
    (void)display;(void)cursor;(void)excluded;(void)maxWidth;(void)maxHeight;(void)error;(void)capacity;
    LACapture *c=[LACapture new];c->fixturePermission=YES;
    c->sourceWidth=c->targetWidth=640;c->sourceHeight=c->targetHeight=480;
    c->diagnosticFps=fps;c->diagnosticQueueDepth=5;
    c->lastScale=2.0;c->lastContentScale=0.5;
    testHandle=*out=(__bridge_retained void *)c;return 0;
}
void la_capture_close(void *handle) {
    LACapture *c=(__bridge_transfer LACapture *)handle;
    c->closed=YES;testHandle=NULL;
}
void *la_test_capture_handle(void) {return testHandle;}

#undef la_input_permission
#undef la_input_inject
int la_input_permission(int request) {(void)request;return 1;}
int la_input_inject(void *handle,uint32_t kind,uint32_t action,uint32_t button,
    uint32_t x,uint32_t y,int32_t wheel,uint32_t page,uint32_t usage,uint32_t point) {
    (void)handle;(void)kind;(void)action;(void)button;(void)x;(void)y;
    (void)wheel;(void)page;(void)usage;
    if(point==1)[NSThread sleepForTimeInterval:0.030];
    if(point==2)return -1;
    return 0; /* No real HID event, TCC query or display mutation. */
}
