package main

/*
#include <stdint.h>
*/
import "C"

import (
	"encoding/json"
	"github.com/netbirdio/netbird/util/letsassistproxy"
	"sync"
)

//export la_proxy_configure
func la_proxy_configure(raw *C.char) *C.char {
	if raw == nil {
		return C.CString("missing proxy configuration")
	}
	if err := letsassistproxy.Configure(C.GoString(raw)); err != nil {
		return C.CString(err.Error())
	}
	return C.CString("")
}

var adapters = struct {
	sync.Mutex
	next  uint64
	items map[uint64]*letsassistproxy.LocalAdapter
}{items: make(map[uint64]*letsassistproxy.LocalAdapter)}

//export la_proxy_adapter_open
func la_proxy_adapter_open() *C.char {
	a, err := letsassistproxy.NewLocalAdapter()
	if err != nil {
		b, _ := json.Marshal(map[string]interface{}{"error": err.Error()})
		return C.CString(string(b))
	}
	adapters.Lock()
	adapters.next++
	id := adapters.next
	adapters.items[id] = a
	adapters.Unlock()
	b, _ := json.Marshal(map[string]interface{}{"id": id, "port": a.Port(), "token": a.Token()})
	return C.CString(string(b))
}

//export la_proxy_adapter_close
func la_proxy_adapter_close(id C.uint64_t) {
	adapters.Lock()
	a := adapters.items[uint64(id)]
	delete(adapters.items, uint64(id))
	adapters.Unlock()
	if a != nil {
		a.Close()
	}
}
