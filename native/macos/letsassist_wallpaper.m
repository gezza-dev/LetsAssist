/* Session-only desktop cover: never writes wallpaper URLs/options/preferences.
 * AppKit destroys these windows even if the process crashes, so dynamic images,
 * per-Space desktops and user changes need no recovery journal on macOS.
 * Uses public CG desktop/icon levels and AppKit all-Spaces window behavior. */
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

@interface LAWallpaperPanel : NSPanel
@end
@implementation LAWallpaperPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end
@interface LAWallpaper : NSObject
@property(strong) NSMutableDictionary<NSNumber *,LAWallpaperPanel *> *panels;
@property BOOL hidden;
- (void)restore;
- (BOOL)refresh;
- (void)screensChanged:(NSNotification *)note;
@end
@implementation LAWallpaper
- (instancetype)init {
    self=[super init];
    if(self) {
        _panels=[NSMutableDictionary new];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screensChanged:)
            name:NSApplicationDidChangeScreenParametersNotification object:nil];
    }
    return self;
}
- (void)restore {
    for(NSWindow *panel in self.panels.allValues) { [panel orderOut:nil];[panel close]; }
    [self.panels removeAllObjects];self.hidden=NO;
}
- (BOOL)refresh {
    if(!self.hidden)return YES;
    @try {
        NSMutableSet *current=[NSMutableSet new];
        for(NSScreen *screen in NSScreen.screens) {
            NSNumber *key=screen.deviceDescription[@"NSScreenNumber"];
            if(!key || NSIsEmptyRect(screen.frame))continue;
            [current addObject:key];
            LAWallpaperPanel *panel=self.panels[key];
            if(!panel) {
                panel=[[LAWallpaperPanel alloc] initWithContentRect:screen.frame
                  styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
                  backing:NSBackingStoreBuffered defer:NO];
                if(!panel) { [self restore];return NO; }
                self.panels[key]=panel;
                panel.releasedWhenClosed=NO;panel.hidesOnDeactivate=NO;panel.canHide=NO;
                panel.level=CGWindowLevelForKey(kCGDesktopWindowLevelKey)+1;
                panel.ignoresMouseEvents=YES;panel.excludedFromWindowsMenu=YES;
                panel.hasShadow=NO;panel.opaque=YES;panel.backgroundColor=NSColor.blackColor;
                panel.animationBehavior=NSWindowAnimationBehaviorNone;
                panel.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|
                  NSWindowCollectionBehaviorStationary|NSWindowCollectionBehaviorIgnoresCycle|
                  NSWindowCollectionBehaviorFullScreenAuxiliary;
            }
            if(!NSEqualRects(panel.frame,screen.frame))[panel setFrame:screen.frame display:YES];
            if(!panel.visible)[panel orderFrontRegardless];
            [panel displayIfNeeded];
        }
        for(NSNumber *key in self.panels.allKeys)if(![current containsObject:key]) {
            [self.panels[key] orderOut:nil];[self.panels[key] close];[self.panels removeObjectForKey:key];
        }
        return YES;
    } @catch(NSException *exception) { (void)exception;[self restore];return NO; }
}
- (void)screensChanged:(NSNotification *)note { (void)note;[self refresh]; }
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self];[self restore]; }
@end
void *la_wallpaper_open(void) {
    if(!NSThread.isMainThread || !NSApp)return NULL;
    @autoreleasepool { return (__bridge_retained void *)[LAWallpaper new]; }
}
int la_wallpaper_hide(void *handle) {
    if(!handle || !NSThread.isMainThread)return -1;
    @autoreleasepool {
        LAWallpaper *s=(__bridge LAWallpaper *)handle;s.hidden=YES;
        return [s refresh]?0:-1;
    }
}
int la_wallpaper_hidden(void *handle) {
    return handle && ((__bridge LAWallpaper *)handle).hidden;
}
int la_wallpaper_restore(void *handle) {
    if(!handle || !NSThread.isMainThread)return -1;
    @autoreleasepool { [(__bridge LAWallpaper *)handle restore];return 0; }
}
void la_wallpaper_close(void *handle) {
    if(!handle)return;
    @autoreleasepool { LAWallpaper *s=(__bridge_transfer LAWallpaper *)handle;[s restore]; }
}
