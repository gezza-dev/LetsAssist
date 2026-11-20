package darwin

import "sync/atomic"

// The native request may show an asynchronous dialog with its own Settings action.
func openPermissionPane(granted bool, requested *atomic.Bool, request, open func()) {
	if !granted && requested.CompareAndSwap(false, true) {
		request()
		return
	}
	open()
}
