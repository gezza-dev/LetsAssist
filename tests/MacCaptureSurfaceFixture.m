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
            if(seed==1) {
                /* Static Retina fixture: wallpaper gradient and fine glyph-like
                 * edges. No user's desktop is read by this test. */
                unsigned v=30+(x*120/w)+(row*40/h);
                if(row>h/4 && row<h*3/4 && x>w/4 && x<w*3/4) {
                    v=40;
                    if(row%32<12 && x%11<4)v=210;
                }
                y[row*ys+x]=v;
            } else {seed^=seed<<13;seed^=seed>>17;seed^=seed<<5;y[row*ys+x]=16+seed%220;}
        }
        memset(uv,128,us*h/2);CVPixelBufferUnlockBaseAddress(p,0);return p;
    }
}
