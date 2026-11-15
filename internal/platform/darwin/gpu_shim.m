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
    CGRect tiles[64],next[64];
    tiles[0]=CGRectMake(0,0,w,h);
    unsigned count=1;
    BOOL clipped=NO;
    for(unsigned i=0;i<3;i++,cutouts+=4) {
        CGRect hole=CGRectMake(cutouts[0],cutouts[1],cutouts[2],cutouts[3]);
        if(CGRectIsEmpty(hole))continue;
        unsigned n=0;
        for(unsigned j=0;j<count;j++) {
            CGRect rect=tiles[j], overlap=CGRectIntersection(rect,hole);
            if(CGRectIsNull(overlap) || CGRectIsEmpty(overlap)){next[n++]=rect;continue;}
            clipped=YES;
            CGRect parts[]={
                CGRectMake(rect.origin.x,rect.origin.y,rect.size.width,CGRectGetMinY(overlap)-CGRectGetMinY(rect)),
                CGRectMake(rect.origin.x,CGRectGetMaxY(overlap),rect.size.width,CGRectGetMaxY(rect)-CGRectGetMaxY(overlap)),
                CGRectMake(rect.origin.x,overlap.origin.y,CGRectGetMinX(overlap)-CGRectGetMinX(rect),overlap.size.height),
                CGRectMake(CGRectGetMaxX(overlap),overlap.origin.y,CGRectGetMaxX(rect)-CGRectGetMaxX(overlap),overlap.size.height),
            };
            for(unsigned k=0;k<4;k++)if(!CGRectIsEmpty(parts[k]))next[n++]=parts[k];
        }
        memcpy(tiles,next,n*sizeof(*tiles));count=n;
    }
    [CATransaction begin];[CATransaction setDisableActions:YES];
    if(clipped) {
        CAShapeLayer *mask=[CAShapeLayer layer];
        mask.frame=CGRectMake(0,0,w,h);
        CGMutablePathRef path=CGPathCreateMutable();
        CGPathAddRects(path,NULL,tiles,count);
        mask.path=path;CGPathRelease(path);
        viewer->layer.mask=mask;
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
