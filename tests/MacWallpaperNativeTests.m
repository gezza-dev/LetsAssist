/* Synthetic desktop fixtures only. No images or wallpaper paths are saved.
 * --capture requires the already authorized, locally signed app identity;
 * it never requests privacy access. */
#include "../native/macos/letsassist_wallpaper.m"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <assert.h>
#include <stdio.h>
#include <unistd.h>
static void pump(double seconds) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
static NSArray *windowInfo(CGWindowID window) {
    return (__bridge_transfer NSArray *)CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,window);
}
static LAWallpaperPanel *fixture(NSRect frame,NSInteger level,NSColor *color) {
    LAWallpaperPanel *p=[[LAWallpaperPanel alloc] initWithContentRect:frame
      styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    p.releasedWhenClosed=NO;p.level=level;p.backgroundColor=color;p.opaque=YES;
    p.hasShadow=NO;p.ignoresMouseEvents=YES;p.hidesOnDeactivate=NO;p.canHide=NO;
    [p orderFrontRegardless];[p displayIfNeeded];return p;
}
static BOOL sample(NSArray<NSNumber *> *ids,BOOL hidden,FILE *report) {
    __block BOOL done=NO;__block SCShareableContent *content=nil;
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO
      completionHandler:^(SCShareableContent *c,NSError *e){(void)e;content=c;done=YES;}];
    for(int i=0;i<100 && !done;i++)pump(.05);
    if(!content)return NO;
    SCDisplay *display=nil;for(SCDisplay *d in content.displays)if(d.displayID==CGMainDisplayID())display=d;
    NSMutableArray *included=[NSMutableArray new];
    for(SCWindow *w in content.windows)if([ids containsObject:@(w.windowID)])[included addObject:w];
    if(!display || included.count!=ids.count) {
        fprintf(report,"FAIL synthetic capture windows found %lu/%lu\n",(unsigned long)included.count,(unsigned long)ids.count);return NO;
    }
    SCContentFilter *filter=[[SCContentFilter alloc] initWithDisplay:display includingWindows:included];
    SCStreamConfiguration *config=[SCStreamConfiguration new];
    config.width=display.width;config.height=display.height;config.showsCursor=NO;
    done=NO;__block CGImageRef image=NULL;
    [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef img,NSError *e){
        (void)e;if(img)image=CGImageRetain(img);done=YES;
    }];
    for(int i=0;i<100 && !done;i++)pump(.05);
    if(!image)return NO;
    size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);
    uint8_t *pixels=calloc(w*h,4);assert(pixels);
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(pixels,w,h,8,w*4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);
    /* Full-screen green fixture, centered red icon-sized fixture, black cover.
       Interior sample coordinates work in either bitmap Y orientation. */
    uint8_t *background=pixels+((h/4)*w+w/4)*4,*icon=pixels+((h/2)*w+w/2)*4;
    BOOL backgroundOK=hidden?(background[0]<5 && background[1]<5 && background[2]<5):
      (background[0]<5 && background[1]>245 && background[2]<5);
    BOOL iconOK=icon[0]>245 && icon[1]<5 && icon[2]<5;
    fprintf(report,"%s capture %s background RGB=%u,%u,%u, icon RGB=%u,%u,%u\n",
      backgroundOK&&iconOK?"PASS":"FAIL",hidden?"hidden":"restored",
      background[0],background[1],background[2],icon[0],icon[1],icon[2]);
    CGContextRelease(ctx);CGColorSpaceRelease(space);CGImageRelease(image);free(pixels);
    return backgroundOK&&iconOK;
}
int main(int argc,const char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];[NSApp finishLaunching];
        BOOL capture=(argc>1 && strcmp(argv[1],"--capture")==0) ||
          (argc==1 && [NSBundle.mainBundle.bundlePath.pathExtension isEqualToString:@"app"]);
        FILE *report=stdout;
        if(capture) {
            NSString *path=[NSBundle.mainBundle.bundlePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"wallpaper-capture-result.log"];
            report=fopen(path.fileSystemRepresentation,"w");assert(report);setvbuf(report,NULL,_IOLBF,0);
            if(!CGPreflightScreenCaptureAccess()){fprintf(report,"SKIP existing screen permission unavailable\n");fclose(report);return 77;}
        }
        void *handle=la_wallpaper_open();assert(handle);
        LAWallpaper *s=(__bridge LAWallpaper *)handle;
        assert(!la_wallpaper_hidden(handle));
        if(argc>1 && strcmp(argv[1],"--crash-child")==0) {
            assert(la_wallpaper_hide(handle)==0);pump(.1);
            for(NSWindow *p in s.panels.allValues)printf("%ld\n",(long)p.windowNumber);
            fflush(stdout);_exit(23); /* Deliberately bypass dealloc/restore. */
        }
        NSMutableArray *saved=[NSMutableArray new];
        for(NSScreen *screen in NSScreen.screens)[saved addObject:@[
          [NSWorkspace.sharedWorkspace desktopImageURLForScreen:screen]?:NSNull.null,
          [NSWorkspace.sharedWorkspace desktopImageOptionsForScreen:screen]?:@{}]];
        NSWindow *key=NSApp.keyWindow,*main=NSApp.mainWindow;
        assert(la_wallpaper_hide(handle)==0 && la_wallpaper_hidden(handle));
        assert(s.panels.count==NSScreen.screens.count && s.panels.count>0);
        pump(.15);
        NSArray *panels=s.panels.allValues;
        for(NSWindow *p in panels) {
            assert(p.visible && !p.canBecomeKeyWindow && !p.canBecomeMainWindow);
            assert(p.ignoresMouseEvents && !p.hasShadow && !p.canHide && !p.hidesOnDeactivate);
            assert(p.level>CGWindowLevelForKey(kCGDesktopWindowLevelKey));
            assert(p.level<CGWindowLevelForKey(kCGDesktopIconWindowLevelKey));
            assert((p.collectionBehavior&NSWindowCollectionBehaviorCanJoinAllSpaces)!=0);
            assert(NSEqualRects(p.frame,p.screen.frame));
            NSArray *info=windowInfo((CGWindowID)p.windowNumber);
            if(info.count!=1 || [info.firstObject[(id)kCGWindowLayer] integerValue]!=p.level)
                fprintf(report,"window metadata id=%ld count=%lu native=%ld listed=%ld\n",(long)p.windowNumber,(unsigned long)info.count,(long)p.level,(long)[info.firstObject[(id)kCGWindowLayer] integerValue]);
            assert(info.count==1 && [info.firstObject[(id)kCGWindowLayer] integerValue]==p.level);
        }
        assert(NSApp.keyWindow==key && NSApp.mainWindow==main);
        for(int i=0;i<3;i++) {
            assert(la_wallpaper_hide(handle)==0);
            [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
            assert([NSSet setWithArray:s.panels.allValues].count==panels.count);
            for(LAWallpaperPanel *p in panels)assert([s.panels.allValues containsObject:p]);
        }
        assert(la_wallpaper_restore(handle)==0 && !la_wallpaper_hidden(handle));
        for(NSWindow *p in panels)assert(!p.visible);
        for(int i=0;i<4;i++){assert(la_wallpaper_hide(handle)==0);assert(la_wallpaper_restore(handle)==0);}
        fprintf(report,"PASS native lifecycle: levels, display bounds, focus/click-through, all-Spaces flags, idempotence, screen refresh, reconnect\n");
        int result=0;
        if(capture) {
            NSScreen *screen=nil;for(NSScreen *n in NSScreen.screens)if([n.deviceDescription[@"NSScreenNumber"] unsignedIntValue]==CGMainDisplayID())screen=n;
            assert(screen);
            LAWallpaperPanel *green=fixture(screen.frame,CGWindowLevelForKey(kCGDesktopWindowLevelKey),[NSColor colorWithSRGBRed:0 green:1 blue:0 alpha:1]);
            LAWallpaperPanel *red=fixture(NSMakeRect(NSMidX(screen.frame)-32,NSMidY(screen.frame)-32,64,64),
              CGWindowLevelForKey(kCGDesktopIconWindowLevelKey),[NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1]);
            pump(.2);
            NSArray *ids=@[@(green.windowNumber),@(red.windowNumber)];
            result|=!sample(ids,NO,report);
            la_wallpaper_hide(handle);pump(.2);
            NSMutableArray *hiddenIDs=[ids mutableCopy];[hiddenIDs addObject:@(s.panels[screen.deviceDescription[@"NSScreenNumber"]].windowNumber)];
            result|=!sample(hiddenIDs,YES,report);
            la_wallpaper_restore(handle);pump(.2);result|=!sample(ids,NO,report);
            la_wallpaper_hide(handle);pump(.2);la_wallpaper_close(handle);handle=NULL;
            result|=!sample(ids,NO,report);
            [green orderOut:nil];[green close];[red orderOut:nil];[red close];
        }
        if(handle)la_wallpaper_close(handle);
        NSUInteger index=0;
        for(NSScreen *screen in NSScreen.screens) {
            NSArray *now=@[[NSWorkspace.sharedWorkspace desktopImageURLForScreen:screen]?:NSNull.null,
              [NSWorkspace.sharedWorkspace desktopImageOptionsForScreen:screen]?:@{}];
            assert([now isEqual:saved[index++]]);
        }
        fprintf(report,"PASS wallpaper URL/options unchanged\n");
        /* A separate process exits without cleanup: WindowServer must remove its
           session-only cover. We inspect only window IDs printed by that fixture. */
        NSTask *child=[NSTask new];child.executableURL=[NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments[0]];
        child.arguments=@[@"--crash-child"];NSPipe *pipe=[NSPipe pipe];child.standardOutput=pipe;
        NSError *error=nil;assert([child launchAndReturnError:&error]);
        NSData *data=[pipe.fileHandleForReading readDataToEndOfFile];[child waitUntilExit];assert(child.terminationStatus==23);
        NSString *lines=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];assert(lines.length);
        pump(.2);
        for(NSString *line in [lines componentsSeparatedByString:@"\n"])if(line.length)assert(windowInfo(line.intValue).count==0);
        fprintf(report,"PASS abrupt process exit removes desktop covers\nRESULT %s\n",result?"FAIL":"PASS");
        if(capture)fclose(report);return result;
    }
}
