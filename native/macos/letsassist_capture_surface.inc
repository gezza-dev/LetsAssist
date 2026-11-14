/* Native capture ABI. Native locks never call the application sink. */
int la_capture_diagnostics(void *handle,LACaptureDiagnostics *out,uint32_t capacity) {
    if(!handle || !out || capacity<sizeof(*out))return -1;
    LACapture *c=(__bridge LACapture *)handle;
    pthread_mutex_lock(&c->lock);
    uint64_t now=capture_now_us();
    *out=c->diagnostic;memset(&c->diagnostic,0,sizeof(c->diagnostic));
    out->elapsed_us=now-c->diagnosticStart;c->diagnosticStart=now;
    out->capture_id=c->captureId;
    out->source_width=c->sourceWidth;out->source_height=c->sourceHeight;
    out->target_width=c->targetWidth;out->target_height=c->targetHeight;
    out->fps=c->diagnosticFps;out->queue_depth=c->diagnosticQueueDepth;
    out->last_arrival_us=c->lastCompleteArrival;out->last_pts_us=c->lastPts;
    out->last_display_us=c->lastDisplay;
    out->pts_host_offset_us=(int64_t)c->lastPts-(int64_t)c->lastCompleteArrival;
    out->pts_display_offset_us=(int64_t)c->lastPts-(int64_t)c->lastDisplay;
    out->scale_factor=c->lastScale;out->content_scale=c->lastContentScale;
    pthread_mutex_unlock(&c->lock);return 0;
}
int la_capture_open_surface(uint32_t display,uint32_t fps,int cursor,
    uint32_t excluded,uint32_t maxWidth,uint32_t maxHeight,void **out,
    char *error,uint32_t capacity) {
    if(maxWidth<2 || maxHeight<2 || maxWidth>8192 || maxHeight>8192)return -1;
    return capture_open(display,fps,cursor,excluded,maxWidth,maxHeight,out,error,capacity);
}
int la_capture_surface_notify(void *handle,LACaptureNotify callback,void *context) {
    LACapture *c=(__bridge LACapture *)handle;if(!c)return -1;
    pthread_mutex_lock(&c->lock);
    c->notify=callback;c->notifyContext=context;
    if(callback && !c->closed && c->generation!=c->consumed){c->diagnostic.notifications++;callback(context);}
    pthread_mutex_unlock(&c->lock);return 0;
}
int la_capture_surface_size(void *handle,uint32_t maxWidth,uint32_t maxHeight,
    char *error,uint32_t capacity) {
    @autoreleasepool {
        LACapture *c=(__bridge LACapture *)handle;
        if(!c || maxWidth<2 || maxHeight<2 || maxWidth>8192 || maxHeight>8192)return -1;
        uint32_t w=c->sourceWidth,h=c->sourceHeight;capture_default_size(&w,&h);
        la_capture_target_size(&w,&h,maxWidth,maxHeight);
        pthread_mutex_lock(&c->lock);
        if(c->closed){pthread_mutex_unlock(&c->lock);return -1;}
        if(w==c->targetWidth && h==c->targetHeight){pthread_mutex_unlock(&c->lock);return 0;}
        c->targetWidth=w;c->targetHeight=h;
        c->diagnostic.configuration_changes++;
        c->consumed=c->generation;
        if(c->latest){CVPixelBufferRelease(c->latest);c->latest=NULL;}
        c->latestArrival=0;
        SCStreamConfiguration *config=c->configuration;
        config.width=w;config.height=h;
        pthread_mutex_unlock(&c->lock);
        dispatch_semaphore_t done=dispatch_semaphore_create(0);
        [c.stream updateConfiguration:config completionHandler:^(NSError *e) {
            pthread_mutex_lock(&c->lock);
            if(e)c->failure=capture_error(e);
            pthread_mutex_unlock(&c->lock);dispatch_semaphore_signal(done);
        }];
        long timeout=dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC));
        pthread_mutex_lock(&c->lock);
        if(timeout)c->failure=@"ScreenCaptureKit reconfiguration timed out";
        BOOL failed=c->failure!=nil;
        if(failed)snprintf(error,capacity,"%s",c->failure.UTF8String);
        pthread_mutex_unlock(&c->lock);
        return failed?-1:0;
    }
}
int la_capture_surface_acquire(void *handle,void **buffer,uint32_t *w,
    uint32_t *h,uint64_t *timestamp,uint32_t *idle,char *error,uint32_t capacity) {
    LACapture *c=(__bridge LACapture *)handle;
    *buffer=NULL;*idle=0;if(!c)return -1;
    uint64_t started=capture_now_us();
    pthread_mutex_lock(&c->lock);
    if(c->lastAcquire)capture_timing(&c->diagnostic.acquire_gap,started-c->lastAcquire);
    c->lastAcquire=started;
    BOOL allowed=CGPreflightScreenCaptureAccess();
#if defined(LETSASSIST_CAPTURE_SURFACE_FIXTURE)
    allowed=allowed || c->fixturePermission;
#endif
    if(c->closed || c->failure || !allowed) {
        snprintf(error,capacity,"%s",c->failure?c->failure.UTF8String:"Screen Recording permission was revoked or capture stopped");
        c->diagnostic.errors++;capture_timing(&c->diagnostic.acquire_cost,capture_now_us()-started);
        pthread_mutex_unlock(&c->lock);return -1;
    }
    *idle=c->idleFrames>0; /* Observation only; never a pixel-difference claim. */
    if(!c->latest || c->generation==c->consumed){c->diagnostic.empty++;
        capture_timing(&c->diagnostic.acquire_cost,capture_now_us()-started);
        pthread_mutex_unlock(&c->lock);return 1;}
    CVPixelBufferRef p=c->latest;
    if(CVPixelBufferGetPixelFormatType(p)!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
        CVPixelBufferGetPlaneCount(p)!=2) {
        snprintf(error,capacity,"ScreenCaptureKit did not supply NV12 video range");
        c->diagnostic.errors++;capture_timing(&c->diagnostic.acquire_cost,capture_now_us()-started);
        pthread_mutex_unlock(&c->lock);return -1;
    }
    if(!c->surfacesAcquired) {
        CFStringRef names[]={kCVImageBufferYCbCrMatrixKey,kCVImageBufferColorPrimariesKey,kCVImageBufferTransferFunctionKey};
        for(unsigned i=0;i<3;i++) {
            CFTypeRef value=CVBufferCopyAttachment(p,names[i],NULL);
            CFStringRef description=value?CFCopyDescription(value):CFSTR("missing (requested sRGB + BT.601 contract)");
            char text[256]={0};CFStringGetCString(description,text,sizeof(text),kCFStringEncodingUTF8);
            fprintf(stderr,"ScreenCaptureKit attachment %u: %s\n",i,text);
            if(value){CFRelease(description);CFRelease(value);}
        }
    }
    *buffer=(void *)CVPixelBufferRetain(p);*w=(uint32_t)CVPixelBufferGetWidth(p);
    *h=(uint32_t)CVPixelBufferGetHeight(p);*timestamp=c->timestamp;
    c->consumed=c->generation;c->surfacesAcquired++;
    c->diagnostic.acquired++;
    if(c->latestArrival)capture_timing(&c->diagnostic.latest_age,capture_now_us()-c->latestArrival);
    capture_timing(&c->diagnostic.acquire_cost,capture_now_us()-started);
    pthread_mutex_unlock(&c->lock);return 0;
}
void la_capture_surface_release(void *buffer) {if(buffer)CVPixelBufferRelease(buffer);}
int la_capture_surface_bgra(void *buffer,void *pixels,uint64_t bytes,
    uint32_t stride,char *error,uint32_t capacity) {
    @autoreleasepool {
        CVPixelBufferRef p=buffer;if(!p || !pixels)return -1;
        size_t w=CVPixelBufferGetWidth(p),h=CVPixelBufferGetHeight(p);
        if(stride<w*4 || bytes<(uint64_t)stride*h)return -1;
        /* Compatibility materialization only. Core Image honors buffer color
           attachments; never pretend planar storage is packed BGRA. */
        fenv_t saved;feholdexcept(&saved);
        /* Compatibility readback must work when the GPU codec/backend fails.
           Use CPU Core Image here; successful hardware surfaces stay zero-copy. */
        static CIContext *context;static dispatch_once_t once;
        dispatch_once(&once,^{context=[CIContext contextWithOptions:@{kCIContextCacheIntermediates:@NO,kCIContextUseSoftwareRenderer:@YES}];});
        CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        @try {
            [context render:[CIImage imageWithCVPixelBuffer:p] toBitmap:pixels
                rowBytes:stride bounds:CGRectMake(0,0,w,h) format:kCIFormatBGRA8 colorSpace:space];
        } @catch(NSException *e) {
            snprintf(error,capacity,"%s",e.reason.UTF8String);CGColorSpaceRelease(space);fesetenv(&saved);return -1;
        }
        CGColorSpaceRelease(space);fesetenv(&saved);return 0;
    }
}
