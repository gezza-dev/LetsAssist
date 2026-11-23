//go:build darwin

#import <QuartzCore/CAShapeLayer.h>

#include "../../../native/macos/letsassist_gpu_video.m"

void *la_go_gpu_create(uintptr_t window) {
    NSWindow *w=(__bridge NSWindow *)(void *)window;
    char error[160]={0};
    return la_mac_gpu_video_create((__bridge void *)w.contentView,error,sizeof(error));
}

/* Keep the existing Fyne controls visible where the native video overlaps them. */
void la_go_gpu_layout(void *handle,double x,double y,double w,double h,int show,
                      const double *cutouts,int updateMask) {
    la_mac_gpu_video_layout(handle,x,y,w,h,show!=0);
    if(!updateMask || !handle)return;
    LAGpuViewer *viewer=(__bridge LAGpuViewer *)handle;
    NSView *parent=viewer->view.superview;
    double clipX=x,clipY=y,clipW=w,clipH=h;
    if(parent) {
        double parentW=parent.bounds.size.width,parentH=parent.bounds.size.height;
        clipX=fmax(0.0,x);
        clipY=fmax(0.0,y);
        clipW=fmax(0.0,fmin(parentW,x+w)-clipX);
        clipH=fmax(0.0,fmin(parentH,y+h)-clipY);
    }
    double shiftX=x-clipX,shiftY=y-clipY;
    CGRect bounds=CGRectMake(0,0,clipW,clipH);
    CGPathRef path=NULL;
    /* Only the persistent toolbar and HUD affect the video mask. */
    for(unsigned i=0;i<3;i++,cutouts+=4) {
        CGRect hole=CGRectMake(cutouts[0]+shiftX,cutouts[1]+shiftY,cutouts[2],cutouts[3]);
        if(CGRectIsEmpty(hole) || !CGRectIntersectsRect(bounds,hole))continue;
        if(!path)path=CGPathCreateWithRect(bounds,NULL);
        CGPathRef excluded=CGPathCreateWithRect(hole,NULL);
        CGPathRef remaining=CGPathCreateCopyBySubtractingPath(path,excluded,false);
        CGPathRelease(excluded);
        CGPathRelease(path);
        path=remaining ? remaining : CGPathCreateMutable();
        if(CGPathIsEmpty(path))break;
    }
    [CATransaction begin];[CATransaction setDisableActions:YES];
    if(path) {
        CAShapeLayer *mask=(CAShapeLayer *)viewer->layer.mask;
        if(!mask) {
            mask=[CAShapeLayer layer];
            viewer->layer.mask=mask;
        }
        mask.frame=bounds;
        mask.path=path;CGPathRelease(path);
    } else viewer->layer.mask=nil;
    [CATransaction commit];
}

@interface LAToolbarOverlayView : NSView
@end
@implementation LAToolbarOverlayView
-(NSView *)hitTest:(NSPoint)point { (void) point; return nil; }
@end

void *la_go_gpu_toolbar_create(void *handle) {
    LAGpuViewer *video=(__bridge LAGpuViewer *)handle;
    NSView *parent=video->view.superview;
    if(!parent)return NULL;
    NSView *overlay=[[LAToolbarOverlayView alloc] initWithFrame:NSZeroRect];
    overlay.wantsLayer=YES;
    overlay.hidden=YES;
    [parent addSubview:overlay positioned:NSWindowAbove relativeTo:nil];
    return (__bridge_retained void *)overlay;
}

int la_go_gpu_toolbar_update(void *handle, double x, double y, double w, double h,
                             const uint8_t *rgba, int width, int height, int stride) {
    NSView *overlay=(__bridge NSView *)handle;
    if(!overlay)return 0;
    if(!rgba) {
        overlay.hidden=YES;
        overlay.layer.contents=nil;
        return 1;
    }
    if(width<=0 || height<=0 || stride<width*4)return 0;
    CFDataRef data=CFDataCreate(NULL, rgba, (CFIndex)stride*height);
    if(!data)return 0;
    CGDataProviderRef provider=CGDataProviderCreateWithCFData(data);
    CFRelease(data);
    if(!provider)return 0;
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=CGImageCreate(width,height,8,32,stride,space,
        (CGBitmapInfo)(kCGImageAlphaLast|kCGBitmapByteOrder32Big),provider,NULL,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    if(!image)return 0;

    if(!overlay.superview.isFlipped)y=overlay.superview.bounds.size.height-y-h;
    [CATransaction begin];[CATransaction setDisableActions:YES];
    overlay.frame=NSMakeRect(x,y,w,h);
    overlay.layer.contents=(__bridge id)image;
    overlay.hidden=NO;
    [CATransaction commit];
    CGImageRelease(image);
    return 1;
}

void la_go_gpu_toolbar_destroy(void *handle) {
    NSView *overlay=(__bridge_transfer NSView *)handle;
    [overlay removeFromSuperview];
}

void la_go_gpu_destroy(void *handle) {
    if(!handle)return;
    LAGpuViewer *viewer=(__bridge_transfer LAGpuViewer *)handle;
    pthread_mutex_lock(&viewer->lock);
    viewer->stopped=YES;
    viewer->visible=NO;
    viewer->generation++;
    if(viewer->pending) {
        CVPixelBufferRelease(viewer->pending);
        viewer->pending=NULL;
    }
    if(viewer->lastFrame) {
        CVPixelBufferRelease(viewer->lastFrame);
        viewer->lastFrame=NULL;
    }
    pthread_mutex_unlock(&viewer->lock);
    [viewer->view removeFromSuperview];
    /* Queued GPU blocks retain the viewer until they finish. The renderer is
     * linked into this executable, so we can retire them off the UI thread. */
}
