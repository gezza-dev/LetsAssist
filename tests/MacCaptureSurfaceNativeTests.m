/* Only synthetic SCStream sample buffers; no capture service is started. */
#include "../native/macos/letsassist_capture.m"
#include <assert.h>
@interface LAFakeStream:NSObject
@property unsigned updates;
@property unsigned width,height;
@property BOOL removed;
- (void)updateConfiguration:(SCStreamConfiguration *)config completionHandler:(void (^)(NSError *))completion;
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *))completion;
- (BOOL)removeStreamOutput:(id)output type:(SCStreamOutputType)type error:(NSError **)error;
@end
@implementation LAFakeStream
- (void)updateConfiguration:(SCStreamConfiguration *)config completionHandler:(void (^)(NSError *))completion {
    self.updates++;self.width=(unsigned)config.width;self.height=(unsigned)config.height;
    dispatch_async(dispatch_get_global_queue(0,0),^{completion(nil);});
}
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *))completion {
    dispatch_async(dispatch_get_global_queue(0,0),^{completion(nil);});
}
- (BOOL)removeStreamOutput:(id)output type:(SCStreamOutputType)type error:(NSError **)error {
    (void)output;(void)type;assert(error);*error=nil;self.removed=YES;return YES;
}
@end
static void notified(void *context){(*(unsigned *)context)++;}
static CVPixelBufferRef image(unsigned w,unsigned h) {
    CVPixelBufferRef pixel=NULL;
    assert(!CVPixelBufferCreate(NULL,w,h,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,NULL,&pixel));
    CVBufferSetAttachment(pixel,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_601_4,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pixel,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pixel,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_sRGB,kCVAttachmentMode_ShouldPropagate);
    assert(!CVPixelBufferLockBaseAddress(pixel,0));
    memset(CVPixelBufferGetBaseAddressOfPlane(pixel,0),235,CVPixelBufferGetBytesPerRowOfPlane(pixel,0)*h);
    memset(CVPixelBufferGetBaseAddressOfPlane(pixel,1),128,CVPixelBufferGetBytesPerRowOfPlane(pixel,1)*h/2);
    CVPixelBufferUnlockBaseAddress(pixel,0);return pixel;
}
static void frame(LACapture *c,CVPixelBufferRef pixel,SCFrameStatus status) {
    CMVideoFormatDescriptionRef format=NULL;CMSampleBufferRef buffer=NULL;
    assert(!CMVideoFormatDescriptionCreateForImageBuffer(NULL,pixel,&format));
    CMSampleTimingInfo timing={CMTimeMake(1,30),CMTimeMake(1,30),kCMTimeInvalid};
    assert(!CMSampleBufferCreateReadyWithImageBuffer(NULL,pixel,format,&timing,&buffer));
    CFArrayRef array=CMSampleBufferGetSampleAttachmentsArray(buffer,true);
    NSMutableDictionary *attachments=(__bridge NSMutableDictionary *)CFArrayGetValueAtIndex(array,0);
    attachments[SCStreamFrameInfoStatus]=@(status);
    [c stream:c.stream didOutputSampleBuffer:buffer ofType:SCStreamOutputTypeScreen];
    CFRelease(buffer);CFRelease(format);
}
int main(void) {@autoreleasepool {
    unsigned w=5120,h=2880;capture_default_size(&w,&h);assert(w==2560 && h==1440);
    la_capture_target_size(&w,&h,1280,720);assert(w==1280 && h==720);
    w=2880;h=5120;capture_default_size(&w,&h);assert(w==1440 && h==2560);
    la_capture_target_size(&w,&h,720,1280);assert(w==720 && h==1280);
    w=2560;h=1600;capture_default_size(&w,&h);assert(w==2560 && h==1600);
    w=3440;h=1440;capture_default_size(&w,&h);assert(w==2560 && h==1070);
    CVPixelBufferRef pixel=image(640,480);CFIndex count=CFGetRetainCount(pixel);
    for(unsigned cycle=0;cycle<5;cycle++) {
        LACapture *c=[LACapture new];LAFakeStream *s=[LAFakeStream new];c.stream=(SCStream *)s;
        c->fixturePermission=YES;c->sourceWidth=640;c->sourceHeight=480;
        c->targetWidth=640;c->targetHeight=480;c->configuration=[SCStreamConfiguration new];
        c->configuration.pixelFormat=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
        c->configuration.colorMatrix=kCGDisplayStreamYCbCrMatrix_ITU_R_601_4;
        c->configuration.colorSpaceName=kCGColorSpaceSRGB;
        unsigned wakes=0;assert(!la_capture_surface_notify((__bridge void *)c,notified,&wakes));
        frame(c,pixel,SCFrameStatusIdle);assert(c->idleFrames==1 && c->generation==0 && wakes==0);
        frame(c,pixel,SCFrameStatusComplete);frame(c,pixel,SCFrameStatusComplete);
        assert(wakes==2 && c->completeFrames==2 && c->replacedFrames==1);
        void *lease=NULL;uint32_t width,height,idle;uint64_t timestamp;char error[512]={0};
        assert(!la_capture_surface_acquire((__bridge void *)c,&lease,&width,&height,&timestamp,&idle,error,sizeof(error)));
        assert(lease==pixel && width==640 && height==480 && timestamp>0 && idle==1);
        void *empty=NULL;assert(la_capture_surface_acquire((__bridge void *)c,&empty,&width,&height,&timestamp,&idle,error,sizeof(error))==1 && !empty);
        assert(!la_capture_surface_notify((__bridge void *)c,NULL,NULL));
        frame(c,pixel,SCFrameStatusComplete);assert(wakes==2);
        assert(!la_capture_surface_size((__bridge void *)c,320,240,error,sizeof(error)));
        assert(s.updates==1 && s.width==320 && s.height==240 && !c->latest);
        frame(c,pixel,SCFrameStatusComplete);assert(!c->latest); /* Old geometry rejected. */
        CVPixelBufferRef smaller=image(320,240);frame(c,smaller,SCFrameStatusComplete);
        assert(c->latest==smaller);
        assert(!la_capture_surface_size((__bridge void *)c,8192,8192,error,sizeof(error)));
        assert(s.updates==2 && s.width==640 && s.height==480);
        CVPixelBufferRelease(smaller);
        c->fixturePermission=NO;
        /* Simulated revocation error: availability must not turn into idle. */
        c->failure=@"fixture revoked";
        assert(la_capture_surface_acquire((__bridge void *)c,&empty,&width,&height,&timestamp,&idle,error,sizeof(error))<0);
        c->failure=nil;
        la_capture_close((__bridge_retained void *)c);assert(s.removed && !c->latest);
        /* Lease remains usable after capture stop; compatibility readback only. */
        uint8_t *rgb=malloc(640*480*4);assert(rgb);
        assert(!la_capture_surface_bgra(lease,rgb,640*480*4,2560,error,sizeof(error)));
        for(unsigned ch=0;ch<3;ch++)assert(rgb[(240*640+320)*4+ch]>=250);
        free(rgb);la_capture_surface_release(lease);
        assert(CFGetRetainCount(pixel)==count);
    }
    CVPixelBufferRelease(pixel);
    puts("PASS surface capture: complete/idle/coalescing/notification removal, retained lease after stop, BGRA fallback, update-size old-frame rejection, 5 lifecycle cycles, native sizes landscape/portrait/5K/Retina");
    return 0;
}}
