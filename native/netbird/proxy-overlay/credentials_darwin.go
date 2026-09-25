package letsassistproxy

/*
#cgo LDFLAGS: -framework Security -framework CoreFoundation
#include <Security/Security.h>
#include <CoreFoundation/CoreFoundation.h>
#include <string.h>
static int proxy_key(const unsigned char *create, unsigned char *out) {
 const void *keys[]={kSecClass,kSecAttrService,kSecAttrAccount};
 const void *vals[]={kSecClassGenericPassword,CFSTR("org.letsassist.LetsAssist.proxy"),CFSTR("encryption-key-v1")};
 CFDictionaryRef base=CFDictionaryCreate(NULL,keys,vals,3,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
 CFMutableDictionaryRef q=CFDictionaryCreateMutableCopy(NULL,0,base);
 CFDictionarySetValue(q,kSecReturnData,kCFBooleanTrue);
 CFTypeRef data=NULL;OSStatus status=SecItemCopyMatching(q,&data);
 if(status==errSecItemNotFound && create) {
  CFMutableDictionaryRef add=CFDictionaryCreateMutableCopy(NULL,0,base);
  CFDataRef key=CFDataCreate(NULL,create,32);
  CFDictionarySetValue(add,kSecValueData,key);
  CFDictionarySetValue(add,kSecAttrLabel,CFSTR("LetsAssist proxy encryption key"));
  status=SecItemAdd(add,NULL);CFRelease(key);CFRelease(add);
  if(status==errSecSuccess || status==errSecDuplicateItem) status=SecItemCopyMatching(q,&data);
 }
 if(status==errSecSuccess) {
  if(!data || CFGetTypeID(data)!=CFDataGetTypeID() || CFDataGetLength(data)!=32) status=errSecDecode;
  else memcpy(out,CFDataGetBytePtr(data),32);
 }
 if(data)CFRelease(data);CFRelease(q);CFRelease(base);return status;
}
*/
import "C"

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"strings"
)

const protectedPrefix = "mac-keychain-v1:"

var proxyAssociated = []byte("LetsAssist proxy password v1")

func proxyCipher(create bool) (cipher.AEAD, error) {
	key := make([]byte, 32)
	defer clear(key)
	var candidate *C.uchar
	fresh := make([]byte, 32)
	defer clear(fresh)
	if create {
		if _, err := rand.Read(fresh); err != nil {
			return nil, err
		}
		candidate = (*C.uchar)(&fresh[0])
	}
	if status := C.proxy_key(candidate, (*C.uchar)(&key[0])); status != 0 {
		return nil, fmt.Errorf("proxy Keychain access failed (%d)", status)
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}
func ProtectPassword(password string) (string, error) {
	if password == "" {
		return "", nil
	}
	if len(password) > 4096 {
		return "", fmt.Errorf("proxy password exceeds size limit")
	}
	a, err := proxyCipher(true)
	if err != nil {
		return "", err
	}
	nonce := make([]byte, a.NonceSize())
	if _, err = rand.Read(nonce); err != nil {
		return "", err
	}
	sealed := a.Seal(nonce, nonce, []byte(password), proxyAssociated)
	return protectedPrefix + base64.StdEncoding.EncodeToString(sealed), nil
}
func loadPassword(encoded string) (string, error) {
	if encoded == "" {
		return "", nil
	}
	if len(encoded) > 11000 || !strings.HasPrefix(encoded, protectedPrefix) {
		return "", fmt.Errorf("invalid protected proxy password format")
	}
	sealed, err := base64.StdEncoding.DecodeString(strings.TrimPrefix(encoded, protectedPrefix))
	if err != nil || len(sealed) > 8192 {
		return "", fmt.Errorf("invalid protected proxy password")
	}
	a, err := proxyCipher(false)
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
func UnprotectPassword(value string) (string, error) { return loadPassword(value) }
