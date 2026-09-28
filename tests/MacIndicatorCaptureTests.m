/* Local-only integration fixture. It never asks for screen permission, saves
 * desktop images, connects to a peer, or changes the user's settings. */
#include "../native/macos/letsassist_indicator.m"
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
extern uint32_t la_capture_permission(int request);
extern int la_capture_open_excluding_window(uint32_t,uint32_t,int,uint32_t,void **,char *,uint32_t);
extern int la_capture_copy(void *,void *,uint64_t,uint32_t *,uint32_t *,uint32_t *,char *,uint32_t);
extern void la_capture_close(void *);
static int sample_capture(uint32_t excluded,NSRect indicator,BOOL expectGreen,FILE *report) {
    void *capture=NULL;char error[512]={0};
    int result=la_capture_open_excluding_window(CGMainDisplayID(),10,0,excluded,&capture,error,sizeof(error));
    if(result) { fprintf(report,"FAIL capture open: %s\n",error);return 1; }
    uint8_t *pixels=NULL;uint64_t capacity=0;uint32_t w=0,h=0,stride=0;
    int valid=0,frames=0;uint8_t sample[3]={0};
    for(int attempt=0;attempt<80 && !valid;attempt++) {
        result=la_capture_copy(capture,pixels,capacity,&w,&h,&stride,error,sizeof(error));
        if(result==2) { capacity=(uint64_t)stride*h;pixels=realloc(pixels,capacity);if(!pixels)break; }
        else if(result==0) {
            frames++;
            CGRect bounds=CGDisplayBounds(CGMainDisplayID());
            uint32_t x=(uint32_t)((NSMinX(indicator)+5)*w/bounds.size.width);
            uint32_t y=(uint32_t)((bounds.size.height-NSMaxY(indicator)+5)*h/bounds.size.height);
            if(x>=w || y>=h)break;
            uint8_t *p=pixels+(uint64_t)y*stride+x*4;
            memcpy(sample,p,3);
            valid=expectGreen?(p[1]>200 && p[0]<40 && p[2]<40):(p[0]>150 && p[1]>200 && p[2]>150);
        } else if(result<0)break;
        if(!valid)[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    free(pixels);la_capture_close(capture);
    if(!valid)fprintf(report,"Diagnostic: frames=%d status=%d size=%ux%u fixture=(%.0f,%.0f %.0fx%.0f) BGR=%u,%u,%u error=%s\n",
      frames,result,w,h,indicator.origin.x,indicator.origin.y,indicator.size.width,indicator.size.height,
      sample[0],sample[1],sample[2],error);
    fprintf(report,"%s actual ScreenCaptureKit frame: %s\n",valid?"PASS":"FAIL",
      expectGreen?"only the indicator excluded; green fixture underneath retained":"indicator visible without exclusion");
    return valid?0:1;
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];[NSApp finishLaunching];
        NSString *path=[NSBundle.mainBundle.bundlePath.stringByDeletingLastPathComponent
          stringByAppendingPathComponent:@"indicator-capture-result.log"];
        FILE *report=fopen(path.fileSystemRepresentation,"w");if(!report)return 1;
        setvbuf(report,NULL,_IOLBF,0);
        if(!la_capture_permission(0)) { fprintf(report,"SKIP existing screen permission unavailable; no prompt requested\n");fclose(report);return 77; }
        void *handle=la_indicator_open(12,5,8,230);if(!handle){fclose(report);return 1;}
        la_indicator_show(handle,"LetsAssist remote control active");
        LAIndicator *indicator=(__bridge LAIndicator *)handle;
        LAIndicatorPanel *background=[[LAIndicatorPanel alloc] initWithContentRect:NSInsetRect(indicator.panel.frame,-3,-3)
          styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        background.releasedWhenClosed=NO;background.level=NSFloatingWindowLevel-1;
        background.canHide=NO;background.hidesOnDeactivate=NO;
        background.backgroundColor=[NSColor colorWithSRGBRed:0 green:1 blue:0 alpha:1];
        background.ignoresMouseEvents=YES;background.hasShadow=NO;
        [background orderFrontRegardless];[background displayIfNeeded];[indicator.panel displayIfNeeded];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        fprintf(report,"Fixture state: appHidden=%d indicatorVisible=%d backdropVisible=%d occlusion=%lu IDs=%ld,%ld\n",
          NSApp.hidden,indicator.panel.visible,background.visible,(unsigned long)indicator.panel.occlusionState,
          (long)indicator.panel.windowNumber,(long)background.windowNumber);
        CGRect displayBounds=CGDisplayBounds(CGMainDisplayID());
        fprintf(report,"Display: CG=%.0fx%.0f NS=%.0fx%.0f sharing=%lu,%lu\n",
          displayBounds.size.width,displayBounds.size.height,indicator.panel.screen.frame.size.width,
          indicator.panel.screen.frame.size.height,(unsigned long)indicator.panel.sharingType,(unsigned long)background.sharingType);
        NSArray *own=(__bridge_transfer NSArray *)CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,
          (CGWindowID)indicator.panel.windowNumber);
        fprintf(report,"Own window bounds: %s\n",[own.firstObject[(id)kCGWindowBounds] description].UTF8String);
        int result=sample_capture(0,indicator.panel.frame,NO,report);
        result|=sample_capture(la_indicator_window(handle),indicator.panel.frame,YES,report);
        /* Hiding/showing changes neither the native window ID nor exclusion. */
        la_indicator_hide(handle);la_indicator_show(handle,"LetsAssist session active");
        [background setFrame:NSInsetRect(indicator.panel.frame,-3,-3) display:YES];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        result|=sample_capture(la_indicator_window(handle),indicator.panel.frame,YES,report);
        void *capture=NULL;char error[512]={0};
        int missing=la_capture_open_excluding_window(CGMainDisplayID(),10,0,UINT32_MAX,&capture,error,sizeof(error));
        if(missing==0 || capture!=NULL){result=1;la_capture_close(capture);}
        fprintf(report,"%s capture refuses a missing indicator exclusion\n",missing!=0 && capture==NULL?"PASS":"FAIL");
        la_indicator_close(handle);[background orderOut:nil];[background close];
        fprintf(report,"RESULT %s\n",result?"FAIL":"PASS");fclose(report);
        return result;
    }
}
