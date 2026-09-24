/* Separate Keychain item for the complete NetBird configuration. No disk fallback. */
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <stdint.h>
#include <string.h>
int la_settings_abi(void) { return 1; }
static CFDictionaryRef query(const char *account) {
    if (!account || strlen(account)>128) return NULL;
    CFStringRef name=CFStringCreateWithCString(NULL,account,kCFStringEncodingUTF8);
    if (!name) return NULL;
    const void *keys[]={kSecClass,kSecAttrService,kSecAttrAccount};
    const void *values[]={kSecClassGenericPassword,CFSTR("org.letsassist.LetsAssist.netbird"),name};
    CFDictionaryRef result=CFDictionaryCreate(NULL,keys,values,3,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFRelease(name);return result;
}
/* 0=found, 1=absent; negative OSStatus=error. Fixed bounded output, no partial copy. */
int la_settings_read(const char *account,void *out,uint32_t capacity,uint32_t *length) {
    *length=0;CFDictionaryRef base=query(account);if (!base) return errSecParam;
    CFMutableDictionaryRef q=CFDictionaryCreateMutableCopy(NULL,0,base);CFRelease(base);
    CFDictionarySetValue(q,kSecReturnData,kCFBooleanTrue);
    CFDictionarySetValue(q,kSecMatchLimit,kSecMatchLimitOne);
    CFTypeRef data=NULL;OSStatus status=SecItemCopyMatching(q,&data);CFRelease(q);
    if (status==errSecItemNotFound) return 1;
    if (status==errSecSuccess) {
        if (!data || CFGetTypeID(data)!=CFDataGetTypeID() || CFDataGetLength(data)>capacity) status=errSecDecode;
        else { *length=(uint32_t)CFDataGetLength(data);if (*length) memcpy(out,CFDataGetBytePtr(data),*length); }
    }
    if(data) CFRelease(data);return status;
}
int la_settings_write(const char *account,const void *bytes,uint32_t length) {
    if(!bytes || !length || length>16384) return errSecParam;
    CFDictionaryRef q=query(account);if(!q) return errSecParam;
    CFDataRef data=CFDataCreate(NULL,bytes,length);
    const void *keys[]={kSecValueData};const void *values[]={data};
    CFDictionaryRef update=CFDictionaryCreate(NULL,keys,values,1,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    OSStatus status=SecItemUpdate(q,update);
    if(status==errSecItemNotFound) {
        CFMutableDictionaryRef add=CFDictionaryCreateMutableCopy(NULL,0,q);
        CFDictionarySetValue(add,kSecValueData,data);
        CFDictionarySetValue(add,kSecAttrLabel,CFSTR("LetsAssist NetBird configuration"));
        status=SecItemAdd(add,NULL);CFRelease(add);
    }
    CFRelease(update);CFRelease(data);CFRelease(q);return status;
}
int la_settings_delete(const char *account) {
    CFDictionaryRef q=query(account);if(!q) return errSecParam;
    OSStatus status=SecItemDelete(q);CFRelease(q);return status==errSecItemNotFound?0:status;
}
