/* User vault with on-demand migration of the original NetBird Keychain item. */
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include "letsassist_user_vault.h"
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
static int legacy_read(const char *account,void *out,uint32_t capacity,uint32_t *length) {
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
static int record_name(const char *account,char name[160]) {
    if(!account || strlen(account)>128) return errSecParam;
    snprintf(name,160,"netbird.%s",account);return 0;
}
int la_settings_read(const char *account,void *out,uint32_t capacity,uint32_t *length) {
    if(!out || !length || capacity>16384) return errSecParam;
    *length=0;char name[160];int status=record_name(account,name);if(status) return status;
    status=la_user_vault_read(NULL,name,out,capacity,length);
    if(status!=1) return status==0 && *length==0 ? 1 : status;
    uint8_t previous[16384]={0};uint32_t size=0;
    status=legacy_read(account,previous,sizeof(previous),&size);
    /* A missing legacy item is remembered with an authenticated tombstone. */
    if(status==1) {status=0;size=0;}
    if(!status) status=la_user_vault_write(NULL,name,previous,size,0);
    volatile uint8_t *p=previous;for(size_t i=0;i<sizeof(previous);i++) p[i]=0;
    if(status) return status;
    status=la_user_vault_read(NULL,name,out,capacity,length);
    return status==0 && *length==0 ? 1 : status;
}
int la_settings_write(const char *account,const void *bytes,uint32_t length) {
    if(!bytes || !length || length>16384) return errSecParam;
    char name[160];int status=record_name(account,name);if(status) return status;
    return la_user_vault_write(NULL,name,bytes,length,1);
}
int la_settings_delete(const char *account) {
    char name[160];int status=record_name(account,name);if(status) return status;
    return la_user_vault_write(NULL,name,NULL,0,1);
}
