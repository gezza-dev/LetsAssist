//go:build darwin && cgo

package darwin

import (
	"io"
	"testing"
)

func TestDarwinNewInputInjectorNoCrashOnInitAndSelectMonitor(t *testing.T) {
	prov := NewProvider()
	inj := prov.NewInputInjector()
	if inj == nil {
		t.Fatal("expected non-nil InputInjector on darwin")
	}
	if ms, ok := inj.(interface{ SelectMonitor(int) }); ok {
		ms.SelectMonitor(0)
	}
	inj.SetEnabled(false)
	if cl, ok := inj.(io.Closer); ok {
		if err := cl.Close(); err != nil {
			t.Fatalf("Close: %v", err)
		}
	}
}
