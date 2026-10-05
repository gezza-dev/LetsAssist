/* Test-only library; never included in a shipped bundle. */
#import <CoreVideo/CoreVideo.h>
#include <stdint.h>
void *la_fixture_capture_surface(uint32_t w,uint32_t h,uint32_t seed) {
    @autoreleasepool {
        CVPixelBufferRef p=NULL;
        NSDictionary *options=@{(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey:@{}};
        if(CVPixelBufferCreate(NULL,w,h,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            (__bridge CFDictionaryRef)options,&p))return NULL;
        CVBufferSetAttachment(p,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_601_4,kCVAttachmentMode_ShouldPropagate);
        CVBufferSetAttachment(p,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
        CVBufferSetAttachment(p,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_sRGB,kCVAttachmentMode_ShouldPropagate);
        if(CVPixelBufferLockBaseAddress(p,0)){CVPixelBufferRelease(p);return NULL;}
        uint8_t *y=CVPixelBufferGetBaseAddressOfPlane(p,0),*uv=CVPixelBufferGetBaseAddressOfPlane(p,1);
        size_t ys=CVPixelBufferGetBytesPerRowOfPlane(p,0),us=CVPixelBufferGetBytesPerRowOfPlane(p,1);
        for(unsigned row=0;row<h;row++)for(unsigned x=0;x<w;x++) {
            seed^=seed<<13;seed^=seed>>17;seed^=seed<<5;y[row*ys+x]=16+seed%220;
        }
        memset(uv,128,us*h/2);CVPixelBufferUnlockBaseAddress(p,0);return p;
    }
}
