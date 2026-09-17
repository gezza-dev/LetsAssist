//go:build windows

package main

/*
#include <stdlib.h>
*/
import "C"
import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"github.com/LetsAssistProject/letsassist/native/netbird/quickrv"
	"sync"
)

//export la_quick_topic
func la_quick_topic(id *C.char) *C.char {
	if id == nil {
		return C.CString("")
	}
	h := sha256.Sum256([]byte("letsassist-quick-rendezvous-v1|" + C.GoString(id)))
	return C.CString(fmt.Sprintf("la-%x", h[:16]))
}

var quickHandles = struct {
	sync.Mutex
	next  uint64
	items map[uint64]*quickrv.Tunnel
}{items: map[uint64]*quickrv.Tunnel{}}

func quickJSON(v any) *C.char { b, _ := json.Marshal(v); return C.CString(string(b)) }

//export la_quick_seal
func la_quick_seal(raw *C.char) *C.char {
	var a struct {
		ID, URL string
		Expires int64
	}
	if raw == nil || json.Unmarshal([]byte(C.GoString(raw)), &a) != nil {
		return quickJSON(map[string]string{"error": "invalid announcement arguments"})
	}
	message, e := quickrv.SealAnnouncement(a.ID, a.URL, a.Expires)
	if e != nil {
		return quickJSON(map[string]string{"error": "could not encrypt announcement"})
	}
	return quickJSON(map[string]string{"message": message})
}

//export la_quick_find
func la_quick_find(raw *C.char) *C.char {
	var a struct {
		ID, Records string
		Now         int64
	}
	if raw == nil || json.Unmarshal([]byte(C.GoString(raw)), &a) != nil {
		return C.CString("")
	}
	return C.CString(quickrv.FindAnnouncement(a.Records, a.ID, a.Now))
}

//export la_quick_start
func la_quick_start(raw *C.char) *C.char {
	var a struct{ ID, Owner, Executable string }
	if raw == nil || json.Unmarshal([]byte(C.GoString(raw)), &a) != nil {
		return quickJSON(map[string]string{"error": "invalid Quick Tunnel parameters"})
	}
	t, e := quickrv.Start(a.ID, a.Owner, a.Executable)
	if e != nil {
		return quickJSON(map[string]string{"error": e.Error()})
	}
	quickHandles.Lock()
	quickHandles.next++
	id := quickHandles.next
	quickHandles.items[id] = t
	quickHandles.Unlock()
	return quickJSON(map[string]any{"id": id, "local": t.Server.URL()})
}

//export la_quick_status
func la_quick_status(id C.ulonglong) *C.char {
	quickHandles.Lock()
	defer quickHandles.Unlock()
	t := quickHandles.items[uint64(id)]
	if t == nil {
		return quickJSON(map[string]string{"error": "Quick Tunnel closed"})
	}
	u, e := t.Status()
	return quickJSON(map[string]string{"url": u, "error": e})
}

//export la_quick_stop
func la_quick_stop(id C.ulonglong) {
	quickHandles.Lock()
	t := quickHandles.items[uint64(id)]
	delete(quickHandles.items, uint64(id))
	quickHandles.Unlock()
	if t != nil {
		t.Close()
	}
}
