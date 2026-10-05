package letsassistproxy

/*
#cgo LDFLAGS: -framework CFNetwork -framework CoreFoundation
#include <CFNetwork/CFNetwork.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
typedef struct { int done; CFArrayRef proxies; } proxy_result;
static void proxy_callback(void *context, CFArrayRef proxies, CFErrorRef error) {
 proxy_result *r=context;r->done=1;
 if(!error && proxies)r->proxies=CFRetain(proxies);
}
static CFArrayRef run_proxy_script(CFTypeRef script, int url, CFURLRef target, double seconds) {
 proxy_result result={0,NULL};CFStreamClientContext context={0,&result,NULL,NULL,NULL};
 CFRunLoopSourceRef source=url ? CFNetworkExecuteProxyAutoConfigurationURL((CFURLRef)script,target,proxy_callback,&context)
  : CFNetworkExecuteProxyAutoConfigurationScript((CFStringRef)script,target,proxy_callback,&context);
 if(!source)return NULL;
 CFStringRef mode=CFSTR("LetsAssistProxyResolution");CFRunLoopRef loop=CFRunLoopGetCurrent();
 CFRunLoopAddSource(loop,source,mode);double end=CFAbsoluteTimeGetCurrent()+seconds;
 while(!result.done && CFAbsoluteTimeGetCurrent()<end)CFRunLoopRunInMode(mode,0.05,true);
 CFRunLoopSourceInvalidate(source);CFRunLoopRemoveSource(loop,source,mode);CFRelease(source);
 return result.proxies;
}
static int resolve_proxy(const char *source,const char *destination,double seconds,char *output,int capacity) {
 output[0]=0;int status=-1;
 CFURLRef target=CFURLCreateWithBytes(NULL,(const UInt8*)destination,strlen(destination),kCFStringEncodingUTF8,NULL);
 if(!target)return -1;
 CFDictionaryRef settings=CFNetworkCopySystemProxySettings();
 CFArrayRef proxies=settings ? CFNetworkCopyProxiesForURL(target,settings) : NULL;
 if(settings)CFRelease(settings);
 if(strcmp(source,"wpad")!=0) {
  if(proxies)CFRelease(proxies);
  CFURLRef pac=CFURLCreateWithBytes(NULL,(const UInt8*)source,strlen(source),kCFStringEncodingUTF8,NULL);
  proxies=pac ? run_proxy_script(pac,1,target,seconds):NULL;
  if(pac)CFRelease(pac);
 }
 if(proxies && CFArrayGetCount(proxies)>0) {
  CFDictionaryRef p=CFArrayGetValueAtIndex(proxies,0);
  CFStringRef type=CFDictionaryGetValue(p,kCFProxyTypeKey);
  CFArrayRef resolved=NULL;
  if(type && CFEqual(type,kCFProxyTypeAutoConfigurationURL)) {
   CFURLRef pac=CFDictionaryGetValue(p,kCFProxyAutoConfigurationURLKey);
   if(pac)resolved=run_proxy_script(pac,1,target,seconds);
  } else if(type && CFEqual(type,kCFProxyTypeAutoConfigurationJavaScript)) {
   CFStringRef js=CFDictionaryGetValue(p,kCFProxyAutoConfigurationJavaScriptKey);
   if(js)resolved=run_proxy_script(js,0,target,seconds);
  } else goto selected;
  CFRelease(proxies);proxies=resolved;
 }
selected:
 if(!proxies)goto done;
 // Do not silently bypass a failed proxy using later DIRECT entries.
 if(CFArrayGetCount(proxies)!=1){status=-2;goto done;}
 CFDictionaryRef p=CFArrayGetValueAtIndex(proxies,0);
 CFStringRef type=CFDictionaryGetValue(p,kCFProxyTypeKey);
 if(!type)goto done;
 if(CFEqual(type,kCFProxyTypeNone)){status=0;goto done;}
 const char *scheme=NULL;
 // macOS Secure Web Proxy means HTTP CONNECT, not TLS to the proxy itself.
 if(CFEqual(type,kCFProxyTypeHTTP)||CFEqual(type,kCFProxyTypeHTTPS))scheme="http";
 else if(CFEqual(type,kCFProxyTypeSOCKS))scheme="socks5";
 if(!scheme)goto done;
 CFStringRef host=CFDictionaryGetValue(p,kCFProxyHostNameKey);
 CFNumberRef number=CFDictionaryGetValue(p,kCFProxyPortNumberKey);int port=0;char h[1024];
 if(!host || !number || !CFStringGetCString(host,h,sizeof(h),kCFStringEncodingUTF8) ||
    !CFNumberGetValue(number,kCFNumberIntType,&port)||port<1||port>65535)goto done;
 int n=snprintf(output,capacity,strchr(h,':') ? "%s://[%s]:%d":"%s://%s:%d",scheme,h,port);
 if(n>0 && n<capacity)status=0;
done:
 if(proxies)CFRelease(proxies);CFRelease(target);return status;
}
*/
import "C"
import (
	"context"
	"fmt"
	"net"
	"net/url"
	"strings"
	"time"
	"unsafe"
)

func resolvePAC(ctx context.Context, source, target string) (string, error) {
	if err := ctx.Err(); err != nil {
		return "", err
	}
	limit := 5 * time.Second
	if deadline, ok := ctx.Deadline(); ok && time.Until(deadline) < limit {
		limit = time.Until(deadline)
	}
	if limit <= 0 {
		return "", context.DeadlineExceeded
	}
	a, b := C.CString(source), C.CString(target)
	defer C.free(unsafe.Pointer(a))
	defer C.free(unsafe.Pointer(b))
	out := make([]byte, 2048)
	status := C.resolve_proxy(a, b, C.double(limit.Seconds()), (*C.char)(unsafe.Pointer(&out[0])), C.int(len(out)))
	if err := ctx.Err(); err != nil {
		return "", err
	}
	if status == -2 {
		return "", fmt.Errorf("system proxy must select one proxy or DIRECT; proxy lists are not supported yet")
	}
	if status != 0 {
		return "", fmt.Errorf("macOS system/PAC proxy resolution failed; connection not attempted")
	}
	value := C.GoString((*C.char)(unsafe.Pointer(&out[0])))
	_, err := Parse(value)
	return value, err
}
func ResolveSystemProxy(target string) (string, error) {
	return resolvePAC(context.Background(), "wpad", target)
}

// Each native HTTP request freezes the selection for its full URL. gRPC and
// NetBird WebSocket dialers continue using the same configuration/resolve logic.
func NewURLAdapter(target string) (*LocalAdapter, error) {
	if strings.HasPrefix(target, "wss://") {
		target = "https://" + strings.TrimPrefix(target, "wss://")
	}
	if strings.HasPrefix(target, "ws://") {
		target = "http://" + strings.TrimPrefix(target, "ws://")
	}
	destination, err := url.Parse(target)
	if err != nil || destination.Host == "" || destination.User != nil || destination.Fragment != "" ||
		(destination.Scheme != "http" && destination.Scheme != "https") {
		return nil, fmt.Errorf("invalid adapter destination")
	}
	cfg := currentConfig()
	p, err := cfg.resolve(context.Background(), target)
	if err != nil {
		return nil, err
	}
	if p == nil {
		return nil, nil
	}
	cfg.PAC = ""
	cfg.URL = p.String()
	adapter, err := newLocalAdapter(func(ctx context.Context, n, a string) (net.Conn, error) {
		return cfg.DialContext(ctx, n, a, (&net.Dialer{}).DialContext)
	})
	if adapter != nil {
		adapter.target.Store(destination)
	}
	return adapter, err
}
