//go:build darwin || linux

package main

/*
#include <stdint.h>
*/
import "C"
import (
	"encoding/json"
	"github.com/netbirdio/netbird/util/letsassistproxy"
)

func proxyResult(value string, err error) *C.char {
	result := map[string]string{"value": value}
	if err != nil {
		result = map[string]string{"error": err.Error()}
	}
	b, _ := json.Marshal(result)
	return C.CString(string(b))
}

//export la_proxy_password_protect
func la_proxy_password_protect(value *C.char) *C.char {
	return proxyResult(letsassistproxy.ProtectPassword(C.GoString(value)))
}

//export la_proxy_password_unprotect
func la_proxy_password_unprotect(value *C.char) *C.char {
	return proxyResult(letsassistproxy.UnprotectPassword(C.GoString(value)))
}

//export la_proxy_resolve_system
func la_proxy_resolve_system(value *C.char) *C.char {
	return proxyResult(letsassistproxy.ResolveSystemProxy(C.GoString(value)))
}

//export la_proxy_adapter_open_url
func la_proxy_adapter_open_url(value *C.char) *C.char {
	a, err := letsassistproxy.NewURLAdapter(C.GoString(value))
	if err != nil {
		return proxyResult("", err)
	}
	if a == nil {
		return C.CString(`{"id":0,"port":0,"token":""}`)
	}
	adapters.Lock()
	adapters.next++
	id := adapters.next
	adapters.items[id] = a
	adapters.Unlock()
	b, _ := json.Marshal(map[string]interface{}{"id": id, "port": a.Port(), "token": a.Token()})
	return C.CString(string(b))
}

//export la_proxy_authorize_url
func la_proxy_authorize_url(value *C.char) *C.char {
	return proxyResult("", letsassistproxy.AuthorizeForURL(C.GoString(value)))
}
