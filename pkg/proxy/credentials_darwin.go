package proxy

/*
#cgo LDFLAGS: -framework Security -framework CoreFoundation
#include <Security/Security.h>
#include <CoreFoundation/CoreFoundation.h>
#include <string.h>
#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <pthread.h>
static int proxy_legacy_key(unsigned char *out) {
 const void *keys[]={kSecClass,kSecAttrService,kSecAttrAccount};
 const void *vals[]={kSecClassGenericPassword,CFSTR("org.letsassist.LetsAssist.proxy"),CFSTR("encryption-key-v1")};
 CFDictionaryRef base=CFDictionaryCreate(NULL,keys,vals,3,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
 CFMutableDictionaryRef q=CFDictionaryCreateMutableCopy(NULL,0,base);
 CFDictionarySetValue(q,kSecReturnData,kCFBooleanTrue);
 CFTypeRef data=NULL;OSStatus status=SecItemCopyMatching(q,&data);
 if(status==errSecSuccess) {
  if(!data || CFGetTypeID(data)!=CFDataGetTypeID() || CFDataGetLength(data)!=32) status=errSecDecode;
  else memcpy(out,CFDataGetBytePtr(data),32);
 }
 if(data)CFRelease(data);CFRelease(q);CFRelease(base);return status;
}
// Load only beside the signed executable/library, never from an environment/working directory.
typedef int (*read_fn)(const char*,const char*,void*,uint32_t,uint32_t*,int);
typedef int (*write_fn)(const char*,const char*,const void*,uint32_t,int);
typedef int (*transform_fn)(const char*,int,const void*,uint32_t,void*,uint32_t,uint32_t*,int);
static read_fn read_key;
static write_fn write_key;
static transform_fn transform_secret;
static pthread_once_t protector_once=PTHREAD_ONCE_INIT;
static void load_protector(void) {
 Dl_info info;char path[PATH_MAX];
 if(!dladdr((const void*)load_protector,&info) || !info.dli_fname || strlen(info.dli_fname)>=sizeof(path))return;
 strcpy(path,info.dli_fname);char *slash=strrchr(path,'/');if(!slash)return;*slash=0;
 size_t n=strlen(path);if(n+80>=sizeof(path))return;
 strcpy(path+n,"/libletsassist_user_vault.dylib");void *library=dlopen(path,RTLD_NOW|RTLD_LOCAL);
 if(!library){strcpy(path+n,"/../Frameworks/libletsassist_user_vault.dylib");library=dlopen(path,RTLD_NOW|RTLD_LOCAL);}
 if(!library){strcpy(path+n,"/../vault-runtime/libletsassist_user_vault.dylib");library=dlopen(path,RTLD_NOW|RTLD_LOCAL);}
 if(!library)return;
 read_key=(read_fn)dlsym(library,"la_user_vault_read_interactive");
 write_key=(write_fn)dlsym(library,"la_user_vault_write");
 transform_secret=(transform_fn)dlsym(library,"la_user_secret_transform_interactive");
}
static int proxy_transform(const char *directory,int encrypt,const void *in,uint32_t length,void *out,uint32_t cap,uint32_t *actual,int interactive) {
 pthread_once(&protector_once,load_protector);
 if(!transform_secret)return -70004;
 return transform_secret(directory,encrypt,in,length,out,cap,actual,interactive);
}
// Compatibility migration only: no new persistent AES key is generated or stored.
static int proxy_vault_key(const char *directory,int interactive,unsigned char *out) {
 pthread_once(&protector_once,load_protector);
 if(!read_key || !write_key)return -70004;
 uint32_t length=0;int status=read_key(directory,"proxy-encryption",out,32,&length,interactive);
 if(status!=1)return status==0 && length!=32 ? -70001 : status;
 if(!interactive)return errSecInteractionNotAllowed;
 unsigned char previous[32]={0};status=proxy_legacy_key(previous);
 if(!status)status=write_key(directory,"proxy-encryption",previous,32,0);
 if(!status)memcpy(out,previous,32); // only the caller's transient legacy cipher cache
 volatile unsigned char *p=previous;for(int i=0;i<32;i++)p[i]=0;
 return status;
}
*/
import "C"

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"encoding/base64"
	"fmt"
	"strings"
	"sync"
	"unsafe"
)

const protectedPrefix = "mac-keychain-v1:"

var proxyAssociated = []byte("LetsAssist proxy password v1")

// Only successful key acquisition is cached. Background requests may open an
// already migrated user vault, but cannot initiate legacy Keychain migration UI.
var proxyKeyCache struct {
	sync.Mutex
	cipher cipher.AEAD
}

var readProxyKey = func(create bool, interactive bool) ([]byte, error) {
	key := make([]byte, 32)
	if create {
		return nil, fmt.Errorf("legacy proxy keys cannot be created")
	}
	allowUI := C.int(0)
	if interactive {
		allowUI = 1
	}
	if status := C.proxy_vault_key(nil, allowUI, (*C.uchar)(&key[0])); status != 0 {
		clear(key)
		return nil, fmt.Errorf("proxy user credential archive failed (%d)", status)
	}
	return key, nil
}

func proxyCipher(create, interactive bool) (cipher.AEAD, error) {
	proxyKeyCache.Lock()
	defer proxyKeyCache.Unlock()
	if proxyKeyCache.cipher != nil {
		return proxyKeyCache.cipher, nil
	}
	key, err := readProxyKey(create, interactive)
	if err != nil {
		return nil, err
	}
	defer clear(key)
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	a, err := cipher.NewGCM(block)
	if err == nil {
		proxyKeyCache.cipher = a
	}
	return a, err
}

const enclavePrefix = "mac-se-v2:"

// Return 1 only for an old ciphertext whose migration has not been authorized.
var transformProxySecret = func(encrypt bool, value string, interactive bool) (string, int) {
	input := []byte(value)
	defer clear(input)
	if len(input) == 0 {
		return "", 0
	}
	output := make([]byte, 16384)
	defer clear(output)
	mode := C.int(0)
	if encrypt {
		mode = 1
	}
	allowUI := C.int(0)
	if interactive {
		allowUI = 1
	}
	var actual C.uint32_t
	status := C.proxy_transform(nil, mode, unsafe.Pointer(&input[0]), C.uint32_t(len(input)),
		unsafe.Pointer(&output[0]), C.uint32_t(len(output)), &actual, allowUI)
	if status != 0 {
		return "", int(status)
	}
	if actual > C.uint32_t(len(output)) {
		return "", -70001
	}
	return string(output[:int(actual)]), 0
}

func ProtectPassword(password string) (string, error) {
	if password == "" {
		return "", nil
	}
	if len(password) > 4096 {
		return "", fmt.Errorf("proxy password exceeds size limit")
	}
	value, status := transformProxySecret(true, password, true)
	if status != 0 {
		return "", fmt.Errorf("proxy password protection failed (%d)", status)
	}
	return value, nil
}

func loadPasswordWithInteraction(encoded string, interactive bool) (string, error) {
	if encoded == "" {
		return "", nil
	}
	if len(encoded) > 11000 || (!strings.HasPrefix(encoded, protectedPrefix) && !strings.HasPrefix(encoded, enclavePrefix)) {
		return "", fmt.Errorf("invalid protected proxy password format")
	}
	value, status := transformProxySecret(false, encoded, interactive)
	if status == 0 {
		return value, nil
	}
	if status != 1 || !strings.HasPrefix(encoded, protectedPrefix) {
		return "", fmt.Errorf("proxy password protection failed (%d)", status)
	}
	sealed, err := base64.StdEncoding.DecodeString(strings.TrimPrefix(encoded, protectedPrefix))
	if err != nil || len(sealed) > 8192 {
		return "", fmt.Errorf("invalid protected proxy password")
	}
	a, err := proxyCipher(false, interactive)
	if err != nil {
		return "", err
	}
	if len(sealed) < a.NonceSize()+a.Overhead() {
		return "", fmt.Errorf("invalid protected proxy password")
	}
	plain, err := a.Open(nil, sealed[:a.NonceSize()], sealed[a.NonceSize():], proxyAssociated)
	if err != nil {
		return "", fmt.Errorf("the saved proxy password could not be read; enter it again and save")
	}
	defer clear(plain)
	return string(plain), nil
}

func loadPassword(value string) (string, error)      { return loadPasswordWithInteraction(value, false) }
func UnprotectPassword(value string) (string, error) { return loadPasswordWithInteraction(value, true) }

// Called only by a user-initiated request, after PAC selected the actual proxy.
func AuthorizeForURL(target string) error {
	cfg := currentConfig()
	p, err := cfg.resolve(context.Background(), target)
	if err != nil {
		return err
	}
	if p == nil || cfg.User == "" || cfg.PasswordProtected == "" || (cfg.CredentialScope != "" && !strings.EqualFold(p.String(), cfg.CredentialScope)) {
		return nil
	}
	_, err = loadPasswordWithInteraction(cfg.PasswordProtected, true)
	return err
}
