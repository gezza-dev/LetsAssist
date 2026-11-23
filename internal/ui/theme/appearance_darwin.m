//go:build darwin && cgo

#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <stdatomic.h>
#include <stdint.h>

// 0 = Light (Aqua), 1 = Dark (DarkAqua), 2 = System (nil)
static _Atomic int g_la_appearance_mode = 1;
static void *kLACenteredTitleKey = &kLACenteredTitleKey;

@interface LACenteredTitleLabel : NSTextField
@end

@implementation LACenteredTitleLabel
- (NSView *)hitTest:(NSPoint)point {
    (void)point;
    // Pass all mouse clicks/drags/double-clicks through to NSTitlebarView.
    return nil;
}
@end

@interface LACenteredTitleController : NSObject {
    __unsafe_unretained NSWindow *_window;
    LACenteredTitleLabel *_label;
    BOOL _observing;
}
- (instancetype)initWithWindow:(NSWindow *)window;
- (void)detach;
@end

@implementation LACenteredTitleController

- (instancetype)initWithWindow:(NSWindow *)window {
    self = [super init];
    if (!self) return nil;

    NSView *closeBtn = [window standardWindowButton:NSWindowCloseButton];
    NSView *titlebar = closeBtn.superview;
    if (!titlebar) return nil;

    _window = window;
    window.titleVisibility = NSWindowTitleHidden;

    LACenteredTitleLabel *label = [LACenteredTitleLabel labelWithString:(window.title ?: @"")];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [NSFont titleBarFontOfSize:0];
    label.alignment = NSTextAlignmentCenter;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.usesSingleLineMode = YES;
    label.backgroundColor = [NSColor clearColor];
    label.drawsBackground = NO;
    label.bezeled = NO;
    label.editable = NO;
    label.selectable = NO;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    [titlebar addSubview:label];

    NSLayoutConstraint *centerX = [label.centerXAnchor constraintEqualToAnchor:titlebar.centerXAnchor];
    centerX.priority = NSLayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        centerX,
        [label.centerYAnchor constraintEqualToAnchor:titlebar.centerYAnchor],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:titlebar.leadingAnchor constant:82.0],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:titlebar.trailingAnchor constant:-82.0],
    ]];

    _label = label;
    [self updateTitle];
    [self updateColor];

    [window addObserver:self forKeyPath:@"title" options:NSKeyValueObservingOptionNew context:NULL];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(windowStateChanged:) name:NSWindowDidBecomeKeyNotification object:window];
    [nc addObserver:self selector:@selector(windowStateChanged:) name:NSWindowDidResignKeyNotification object:window];
    [nc addObserver:self selector:@selector(windowStateChanged:) name:NSWindowDidBecomeMainNotification object:window];
    [nc addObserver:self selector:@selector(windowStateChanged:) name:NSWindowDidResignMainNotification object:window];
    [nc addObserver:self selector:@selector(windowWillClose:) name:NSWindowWillCloseNotification object:window];
    _observing = YES;
    return self;
}

- (void)updateTitle {
    if (_window && _label) {
        _label.stringValue = _window.title ?: @"";
    }
}

- (void)updateColor {
    if (_window && _label) {
        BOOL active = _window.isKeyWindow || _window.isMainWindow;
        _label.textColor = active ? [NSColor windowFrameTextColor] : [NSColor secondaryLabelColor];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    if (object == _window && [keyPath isEqualToString:@"title"]) {
        [self updateTitle];
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)windowStateChanged:(NSNotification *)note {
    (void)note;
    [self updateColor];
}

- (void)windowWillClose:(NSNotification *)note {
    (void)note;
    [self detach];
}

- (void)detach {
    if (!_observing) return;
    _observing = NO;
    if (_window) {
        @try {
            [_window removeObserver:self forKeyPath:@"title"];
        } @catch (NSException *ex) {
            (void)ex;
        }
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_label removeFromSuperview];
    _label = nil;
    _window = nil;
}

- (void)dealloc {
    [self detach];
}

@end

static NSAppearance *appearanceForMode(int mode) {
    if (mode == 0) {
        return [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    }
    if (mode == 1) {
        return [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    }
    return nil;
}

static BOOL isRegularTitledWindow(NSWindow *window) {
    if (!window) return NO;
    if ((window.styleMask & NSWindowStyleMaskTitled) == 0) return NO;
    if ([window isKindOfClass:[NSPanel class]]) return NO;
    if (window.sheetParent != nil) return NO;
    return YES;
}

static void configureWindowOnMainThread(NSWindow *window, NSAppearance *appearance) {
    if (!isRegularTitledWindow(window)) return;

    [window setAppearance:appearance];

    // macOS 13-15 already center NSWindow titles natively; macOS 26+ left-aligns them.
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 && window.toolbar == nil) {
        if (!objc_getAssociatedObject(window, kLACenteredTitleKey)) {
            LACenteredTitleController *ctrl = [[LACenteredTitleController alloc] initWithWindow:window];
            if (ctrl) {
                objc_setAssociatedObject(window, kLACenteredTitleKey, ctrl, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
}

static void ensureWindowObserverInstalled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserverForName:NSWindowDidBecomeKeyNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            if (![note.object isKindOfClass:[NSWindow class]]) return;
            NSWindow *win = (NSWindow *)note.object;
            int mode = atomic_load(&g_la_appearance_mode);
            configureWindowOnMainThread(win, appearanceForMode(mode));
        }];
    });
}

static void applyAppearanceOnMainThread(int mode) {
    if (!NSApp) return;
    ensureWindowObserverInstalled();
    NSAppearance *appearance = appearanceForMode(mode);
    [NSApp setAppearance:appearance];
    for (NSWindow *win in [NSApp windows]) {
        configureWindowOnMainThread(win, appearance);
    }
}

void laThemeApplyAppearance(int mode) {
    atomic_store(&g_la_appearance_mode, mode);
    if (!NSApp) return;
    if ([NSThread isMainThread]) {
        applyAppearanceOnMainThread(mode);
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            applyAppearanceOnMainThread(atomic_load(&g_la_appearance_mode));
        });
    }
}

void laThemeConfigureWindow(uintptr_t nsWindow) {
    if (!nsWindow) return;
    NSWindow *window = (__bridge NSWindow *)(void *)nsWindow;
    int mode = atomic_load(&g_la_appearance_mode);
    void (^apply)(void) = ^{
        if (NSApp) {
            ensureWindowObserverInstalled();
            [NSApp setAppearance:appearanceForMode(mode)];
        }
        configureWindowOnMainThread(window, appearanceForMode(mode));
    };
    if ([NSThread isMainThread]) {
        apply();
    } else {
        dispatch_async(dispatch_get_main_queue(), apply);
    }
}
