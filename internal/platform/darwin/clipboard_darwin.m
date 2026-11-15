#import <AppKit/AppKit.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static NSPasteboard *pasteboard(const char *name) {
    if (name == NULL) return NSPasteboard.generalPasteboard;
    NSString *key = [NSString stringWithUTF8String:name];
    return [NSPasteboard pasteboardWithName:key];
}

uint64_t la_mac_pasteboard_sequence(const char *name) {
    @autoreleasepool {
        return (uint64_t)pasteboard(name).changeCount;
    }
}

int la_mac_pasteboard_read(const char *name, uint64_t *revision, void **bytes,
                          size_t *size, size_t limit) {
    @autoreleasepool {
        NSPasteboard *board = pasteboard(name);
        for (unsigned attempt = 0; attempt < 2; attempt++) {
            NSInteger before = board.changeCount;
            NSString *text = [board stringForType:NSPasteboardTypeString];
            NSInteger after = board.changeCount;
            if (before != after) continue;
            *revision = (uint64_t)after;
            NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
            if (data.length == 0 || data.length > limit) return 0;
            *bytes = malloc(data.length);
            if (*bytes == NULL) return 0;
            memcpy(*bytes, data.bytes, data.length);
            *size = data.length;
            return 1;
        }
        /* The caller can retry on the next poll using the previous revision. */
        return -1;
    }
}

uint64_t la_mac_pasteboard_write(const char *name, const void *bytes, size_t size) {
    @autoreleasepool {
        NSPasteboard *board = pasteboard(name);
        NSString *text = [[NSString alloc] initWithBytes:bytes length:size encoding:NSUTF8StringEncoding];
        if (text != nil) {
            [board clearContents];
            if (size != 0) [board setString:text forType:NSPasteboardTypeString];
        }
        return (uint64_t)board.changeCount;
    }
}

int la_mac_pasteboard_clear_if(const char *name, const void *bytes, size_t size, uint64_t revision) {
    @autoreleasepool {
        NSPasteboard *board = pasteboard(name);
        if ((uint64_t)board.changeCount != revision) return 0;
        NSString *expected = [[NSString alloc] initWithBytes:bytes length:size encoding:NSUTF8StringEncoding];
        if (expected == nil || ![[board stringForType:NSPasteboardTypeString] isEqualToString:expected] ||
            (uint64_t)board.changeCount != revision) return 0;
        [board clearContents];
        return 1;
    }
}
