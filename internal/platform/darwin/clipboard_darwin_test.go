package darwin

import (
	"fmt"
	"os"
	"testing"
	"time"
)

func TestMacClipboardEmptyAndRevisionGuard(t *testing.T) {
	name := fmt.Appendf(nil, "org.letsassist.clipboard-test-%d-%d\x00", os.Getpid(), time.Now().UnixNano())
	board := &macTextClipboard{name: &name[0]}
	if got, revision, ok := board.ReadText(); got != "" || ok || revision != board.Sequence() {
		t.Fatalf("empty board returned text=%q revision=%d present=%t", got, revision, ok)
	}

	const text = "Clipboard È ✓"
	first := board.WriteText(text)
	if got, revision, ok := board.ReadText(); got != text || !ok || revision != first {
		t.Fatalf("text read returned text=%q revision=%d present=%t", got, revision, ok)
	}
	newCopy := board.WriteText(text)
	if first == newCopy || board.ClearIfUnchanged(text, first) {
		t.Fatal("an old lease cleared the newly copied text")
	}
	if !board.ClearIfUnchanged(text, newCopy) {
		t.Fatal("could not clear the unchanged copy")
	}
	if got, _, ok := board.ReadText(); got != "" || ok {
		t.Fatalf("cleared board returned text=%q present=%t", got, ok)
	}
}
