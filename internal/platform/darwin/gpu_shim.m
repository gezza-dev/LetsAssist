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
    CGRect bounds=CGRectMake(0,0,w,h);
    CGPathRef path=NULL;
    /* Three toolbar/HUD rectangles and two rounded menu rectangles. Subtract
     * each from the visible region so overlapping controls stay clipped. */
    for(unsigned i=0;i<5;i++,cutouts+=5) {
        CGRect hole=CGRectMake(cutouts[0],cutouts[1],cutouts[2],cutouts[3]);
        if(CGRectIsEmpty(hole) || !CGRectIntersectsRect(bounds,hole))continue;
        if(!path)path=CGPathCreateWithRect(bounds,NULL);
        double radius=cutouts[4];
        CGPathRef excluded=radius>0 ? CGPathCreateWithRoundedRect(hole,radius,radius,NULL) :
            CGPathCreateWithRect(hole,NULL);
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
