package letsassistproxy

/*
#cgo pkg-config: libsecret-1
#include <libsecret/secret.h>
#include <stdlib.h>
#include <string.h>
static const SecretSchema proxy_schema={
 "org.letsassist.LetsAssist.proxy",SECRET_SCHEMA_NONE,
 {{"account",SECRET_SCHEMA_ATTRIBUTE_STRING},{NULL,0}},
 0,NULL,NULL,NULL,NULL,NULL,NULL,NULL
};
static int proxy_store(const char *account,const char *password) {
 GError *error=NULL;
 int ok=secret_password_store_sync(&proxy_schema,SECRET_COLLECTION_DEFAULT,
  "LetsAssist proxy credential",password,NULL,&error,"account",account,NULL);
 if(error){g_error_free(error);return -1;}return ok?0:-1;
}
static char *proxy_load(const char *account,int interactive) {
 GError *error=NULL;
 if(interactive) {
  char *result=secret_password_lookup_nonpageable_sync(&proxy_schema,NULL,&error,"account",account,NULL);
  if(error){g_error_free(error);return NULL;}
  char *copy=result?g_strdup(result):NULL;if(result)secret_password_free(result);return copy;
 }
 // No UNLOCK flag: background use cannot prompt the user or unlock a vault.
 SecretService *service=secret_service_get_sync(SECRET_SERVICE_OPEN_SESSION,NULL,&error);
 if(!service){if(error)g_error_free(error);return NULL;}
 GHashTable *attributes=secret_attributes_build(&proxy_schema,"account",account,NULL);
 GList *items=secret_service_search_sync(service,&proxy_schema,attributes,SECRET_SEARCH_LOAD_SECRETS,NULL,&error);
 g_hash_table_unref(attributes);char *result=NULL;
 if(!error && items && !items->next && !secret_item_get_locked(items->data)) {
  SecretValue *value=secret_item_get_secret(items->data);
  if(value){const char *text=secret_value_get_text(value);if(text)result=g_strdup(text);secret_value_unref(value);}
 }
 if(error)g_error_free(error);
 g_list_free_full(items,g_object_unref);g_object_unref(service);return result;
}
static void proxy_password_free(char *value){if(value){explicit_bzero(value,strlen(value));g_free(value);}}
*/
import "C"

import (
	"context"
	"fmt"
	"strings"
	"unsafe"

	"github.com/google/uuid"
)

func ProtectPassword(password string) (string, error) {
	if len(password) == 0 {
		return "", nil
	}
	if len(password) > 4096 || strings.IndexByte(password, 0) >= 0 {
		return "", fmt.Errorf("invalid proxy password")
	}
	account := "password-" + uuid.NewString()
	a, p := C.CString(account), C.CString(password)
	defer C.free(unsafe.Pointer(a))
	defer func() { C.explicit_bzero(unsafe.Pointer(p), C.size_t(len(password))); C.free(unsafe.Pointer(p)) }()
	if C.proxy_store(a, p) != 0 {
		return "", fmt.Errorf("cannot store proxy password in Secret Service")
	}
	return "SS1:" + account, nil
}
func linuxPassword(encoded string, interactive bool) (string, error) {
	if encoded == "" {
		return "", nil
	}
	account := strings.TrimPrefix(encoded, "SS1:")
	id := strings.TrimPrefix(account, "password-")
	if account == encoded || id == account {
		return "", fmt.Errorf("invalid Secret Service password reference")
	}
	if _, err := uuid.Parse(id); err != nil {
		return "", fmt.Errorf("invalid Secret Service password reference")
	}
	a := C.CString(account)
	defer C.free(unsafe.Pointer(a))
	allow := 0
	if interactive {
		allow = 1
	}
	value := C.proxy_load(a, C.int(allow))
	if value == nil {
		return "", fmt.Errorf("proxy password is unavailable or the user vault is locked")
	}
	defer C.proxy_password_free(value)
	return C.GoString(value), nil
}
func loadPassword(encoded string) (string, error)      { return linuxPassword(encoded, false) }
func UnprotectPassword(encoded string) (string, error) { return linuxPassword(encoded, true) }
func AuthorizeForURL(target string) error {
	cfg := currentConfig()
	proxy, err := cfg.resolve(context.Background(), target)
	if err != nil {
		return err
	}
	if proxy == nil || cfg.User == "" || cfg.PasswordProtected == "" || (cfg.CredentialScope != "" && !strings.EqualFold(proxy.String(), cfg.CredentialScope)) {
		return nil
	}
	_, err = linuxPassword(cfg.PasswordProtected, true)
	return err
}
