// Foundation transport for Pascal worker threads. ABI 1; no UI callbacks.
#import <Foundation/Foundation.h>
#include <stdint.h>
#include <string.h>

@interface LARequest : NSObject <NSURLSessionDataDelegate, NSURLSessionWebSocketDelegate>
@property NSCondition *condition;
@property NSURLSession *session;
@property NSURLSessionTask *task;
@property NSMutableData *body;
@property NSData *message;
@property NSString *error;
@property NSUInteger limit;
@property NSInteger status;
@property BOOL opened, finished, receiving, sending;
@end
@implementation LARequest
- (instancetype)init {
    if ((self = [super init])) {
        _condition = [NSCondition new]; _body = [NSMutableData new]; _error = @"";
    }
    return self;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))handler {
    (void)session; (void)task; (void)response; (void)request;
    // Never forward authorization or admission data to a redirected destination.
    handler(nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
    (void)session; (void)task;
    [_condition lock];
    _status = [(NSHTTPURLResponse *)response statusCode];
    BOOL tooLarge = response.expectedContentLength > (int64_t)_limit;
    if (tooLarge) _error = @"HTTP response exceeds limit";
    [_condition unlock];
    handler(tooLarge ? NSURLSessionResponseCancel : NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session;
    [_condition lock];
    BOOL tooLarge = data.length > _limit - _body.length;
    if (tooLarge) _error = @"HTTP response exceeds limit";
    else [_body appendData:data];
    [_condition unlock];
    if (tooLarge) [task cancel];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session; (void)task;
    [_condition lock];
    if (error && !_error.length) _error = [NSString stringWithFormat:@"Network error %@ (%ld)", error.domain, (long)error.code];
    _finished = YES; [_condition broadcast]; [_condition unlock];
}
- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task didOpenWithProtocol:(NSString *)protocol {
    (void)session; (void)task; (void)protocol;
    [_condition lock]; _opened = YES; [_condition broadcast]; [_condition unlock];
}
- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task
    didCloseWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason {
    (void)session; (void)task; (void)code; (void)reason;
    [_condition lock]; _finished = YES; [_condition broadcast]; [_condition unlock];
}
@end

static NSString *la_string(const char *s) { return s ? [NSString stringWithUTF8String:s] : @""; }
static BOOL la_token(NSString *s) {
    if (!s.length) return NO;
    NSCharacterSet *valid = [NSCharacterSet characterSetWithCharactersInString:
        @"!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"];
    return [s rangeOfCharacterFromSet:valid.invertedSet].location == NSNotFound;
}
static void la_error(LARequest *r, NSString *s) {
    [r.condition lock]; if (!r.error.length) r.error = s;
    r.finished = YES; [r.condition broadcast]; [r.condition unlock]; [r.task cancel];
}
int32_t la_http_abi(void) { return 1; }
// HTTP carrying API credentials requires HTTPS (literal loopback is test-only).
// The shared relay settings also support ws://, as on Windows; signed and
// encrypted rendezvous envelopes are handled by the shared public transport.
void *la_http_start(const char *url, const char *method, const char *headers,
                    const void *body, uint32_t length, int32_t websocket,
                    uint32_t timeout_ms, uint32_t limit, int32_t direct) {
    @autoreleasepool {
        LARequest *r = [LARequest new]; r.limit = limit;
        NSURL *u = [NSURL URLWithString:la_string(url)];
        NSString *scheme = u.scheme.lowercaseString;
        BOOL local = [@[@"127.0.0.1", @"::1", @"[::1]"] containsObject:u.host];
        BOOL secure = [scheme isEqualToString:websocket ? @"wss" : @"https"];
        BOOL plain = websocket ? [scheme isEqualToString:@"ws"]
                               : (local && [scheme isEqualToString:@"http"]);
        if (!u.host.length || u.user || u.password || u.fragment || (!secure && !plain) ||
            !limit || limit > 16*1024*1024 || length > limit || !timeout_ms || (length && !body)) {
            r.error = @"Invalid or insecure transport request"; r.finished = YES;
            return (__bridge_retained void *)r;
        }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:u];
        request.HTTPMethod = websocket ? @"GET" : la_string(method);
        if (!la_token(request.HTTPMethod)) { r.error = @"Invalid HTTP method"; r.finished = YES; return (__bridge_retained void *)r; }
        for (NSString *line in [la_string(headers) componentsSeparatedByString:@"\r\n"]) {
            if (!line.length) continue;
            NSRange colon = [line rangeOfString:@":"];
            if (colon.location == NSNotFound || colon.location == 0 || [line rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) {
                r.error = @"Invalid HTTP header"; r.finished = YES; return (__bridge_retained void *)r;
            }
            NSString *name = [line substringToIndex:colon.location];
            NSString *value = [[line substringFromIndex:colon.location+1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (!la_token(name)) {
                r.error = @"Invalid HTTP header name"; r.finished = YES; return (__bridge_retained void *)r;
            }
            [request setValue:value forHTTPHeaderField:name];
        }
        if (length) request.HTTPBody = [NSData dataWithBytes:body length:length];
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.timeoutIntervalForRequest = timeout_ms / 1000.0;
        config.timeoutIntervalForResource = websocket ? 7*24*3600 : timeout_ms / 1000.0;
        config.HTTPCookieStorage = nil; config.HTTPShouldSetCookies = NO;
        config.URLCredentialStorage = nil; config.URLCache = nil;
        config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        if (direct) config.connectionProxyDictionary = @{};
        NSOperationQueue *queue = [NSOperationQueue new]; queue.maxConcurrentOperationCount = 1;
        r.session = [NSURLSession sessionWithConfiguration:config delegate:r delegateQueue:queue];
        if (websocket) {
            NSURLSessionWebSocketTask *task = [r.session webSocketTaskWithRequest:request];
            task.maximumMessageSize = limit; r.task = task;
        } else r.task = [r.session dataTaskWithRequest:request];
        [r.task resume];
        return (__bridge_retained void *)r;
    }
}
// 0 pending, 1 successful HTTP completion / WebSocket open, -1 terminal failure.
int32_t la_http_poll(void *handle, int32_t *status) {
    @autoreleasepool {
        LARequest *r = (__bridge LARequest *)handle; [r.condition lock];
        *status = (int32_t)r.status;
        int result = r.error.length ? -1 : ((r.opened || r.finished) ? 1 : 0);
        [r.condition unlock]; return result;
    }
}
// Copies completed HTTP bytes or the current error; returns required byte count.
int32_t la_http_copy(void *handle, void *buffer, uint32_t capacity, int32_t error) {
    @autoreleasepool {
        LARequest *r = (__bridge LARequest *)handle; [r.condition lock];
        NSData *data = error ? [r.error dataUsingEncoding:NSUTF8StringEncoding] : r.body;
        if (capacity >= data.length && data.length) memcpy(buffer, data.bytes, data.length);
        int32_t size = (int32_t)data.length; [r.condition unlock]; return size;
    }
}
void la_http_abort(void *handle) {
    @autoreleasepool { la_error((__bridge LARequest *)handle, @"Transport cancelled"); }
}
// Receiver keeps at most one complete message. Timeouts do not cancel its read.
int32_t la_ws_receive(void *handle, void *buffer, uint32_t capacity, uint32_t timeout_ms) {
    @autoreleasepool {
        LARequest *r = (__bridge LARequest *)handle;
        [r.condition lock];
        if (!r.receiving && !r.message && !r.finished) {
            r.receiving = YES;
            [(NSURLSessionWebSocketTask *)r.task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
                [r.condition lock]; r.receiving = NO;
                if (error || message.type != NSURLSessionWebSocketMessageTypeString) {
                    if (!r.error.length) r.error = error ? @"WebSocket receive failed" : @"Binary WebSocket message rejected";
                    r.finished = YES;
                } else r.message = [message.string dataUsingEncoding:NSUTF8StringEncoding];
                [r.condition broadcast]; [r.condition unlock];
            }];
        }
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout_ms/1000.0];
        while (!r.message && !r.finished && [r.condition waitUntilDate:deadline]) {}
        int32_t result = r.finished ? -2 : -1; // closed / timeout
        if (r.message && !r.finished) {
            if (r.message.length > capacity) { r.error = @"WebSocket buffer too small"; r.finished = YES; result = -2; }
            else { result = (int32_t)r.message.length; if (result) memcpy(buffer, r.message.bytes, result); }
            r.message = nil;
        }
        [r.condition unlock]; return result;
    }
}
int32_t la_ws_send(void *handle, const char *text, uint32_t length, uint32_t timeout_ms) {
    @autoreleasepool {
        LARequest *r = (__bridge LARequest *)handle;
        NSString *s = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
        [r.condition lock];
        if (!s || length > r.limit || r.finished || r.sending) {
            [r.condition unlock]; la_error(r, @"Invalid WebSocket send"); return 0;
        }
        r.sending = YES;
        [(NSURLSessionWebSocketTask *)r.task sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:s]
            completionHandler:^(NSError *error) {
                [r.condition lock]; r.sending = NO;
                if (error) { if (!r.error.length) r.error = @"WebSocket send failed"; r.finished = YES; }
                [r.condition broadcast]; [r.condition unlock];
            }];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout_ms/1000.0];
        while (r.sending && !r.finished && [r.condition waitUntilDate:deadline]) {}
        BOOL timeout = r.sending && !r.finished;
        BOOL ok = !r.sending && !r.finished;
        [r.condition unlock];
        if (timeout) la_error(r, @"WebSocket send timed out");
        return ok;
    }
}
void la_ws_close(void *handle) {
    @autoreleasepool {
        LARequest *r = (__bridge LARequest *)handle;
        [(NSURLSessionWebSocketTask *)r.task cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
        [r.condition lock];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.0];
        while (!r.finished && [r.condition waitUntilDate:deadline]) {}
        BOOL timedOut = !r.finished;
        r.finished = YES; [r.condition broadcast]; [r.condition unlock];
        if (timedOut) [r.task cancel];
    }
}
void la_http_free(void *handle) {
    @autoreleasepool {
        LARequest *r = (__bridge_transfer LARequest *)handle;
        [r.session invalidateAndCancel];
        // Session retains its delegate until the invalidation callback; do not
        // unload this library while any Foundation callbacks may still run.
        r.session = nil;
    }
}
