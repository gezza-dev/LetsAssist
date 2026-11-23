package dialogs

import (
	"strings"
	"sync"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/layout"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/assets"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	uitheme "github.com/LetsAssistProject/letsassist/internal/ui/theme"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
)

const maxDiagnosticLines = 2000

// DiagnosticsWindow buffers local and remote session diagnostic log streams in memory
// and lazily constructs its Fyne window ("LetsAssist - Log") only when opened by the user.
type DiagnosticsWindow struct {
	app fyne.App

	mu         sync.Mutex
	lines      []string
	closed     bool
	win        fyne.Window
	logEntry   *widget.Entry
	autoScroll *widgets.LabeledCheck
	unsubLang  func()
}

func NewDiagnosticsWindow(app fyne.App) *DiagnosticsWindow {
	return &DiagnosticsWindow{
		app: app,
	}
}

func (d *DiagnosticsWindow) ensureWindowLocked() fyne.Window {
	if d.win != nil || d.closed {
		return d.win
	}
	win := d.app.NewWindow(i18n.T("LetsAssist - Log"))
	win.SetIcon(assets.AppIconResource)
	win.Resize(fyne.NewSize(860, 560))

	entry := widget.NewMultiLineEntry()
	entry.TextStyle = fyne.TextStyle{Monospace: true}
	entry.Wrapping = fyne.TextWrapOff
	entry.SetText(strings.Join(d.lines, "\n"))

	autoChk := widgets.NewLabeledCheck(i18n.T("Auto-scroll"), true, nil)

	d.win = win
	d.logEntry = entry
	d.autoScroll = autoChk

	copyBtn := widgets.NewActionButton(i18n.T("Copy"), 95, 32, func() {
		if win.Clipboard() != nil {
			win.Clipboard().SetContent(entry.Text)
		}
	})
	clearBtn := widgets.NewActionButton(i18n.T("Clear"), 95, 32, func() {
		d.Clear()
	})

	toolbar := container.NewBorder(
		nil, nil,
		container.NewCenter(autoChk),
		container.NewHBox(copyBtn, clearBtn),
		layout.NewSpacer(),
	)
	content := container.NewBorder(
		container.NewPadded(toolbar),
		nil, nil, nil,
		container.NewPadded(entry),
	)
	win.SetContent(widgets.NewThemedBox("surface", fyne.NewSize(400, 300), content))
	win.SetCloseIntercept(func() { win.Hide() })
	d.unsubLang = i18n.OnLanguageChange(func(string) {
		fyne.Do(func() {
			d.mu.Lock()
			defer d.mu.Unlock()
			if d.closed {
				return
			}
			win.SetTitle(i18n.T("LetsAssist - Log"))
			autoChk.Text = i18n.T("Auto-scroll")
			autoChk.Refresh()
			copyBtn.SetText(i18n.T("Copy"))
			clearBtn.SetText(i18n.T("Clear"))
		})
	})
	return win
}

func (d *DiagnosticsWindow) Show() {
	d.mu.Lock()
	win := d.ensureWindowLocked()
	joined := strings.Join(d.lines, "\n")
	entry := d.logEntry
	d.mu.Unlock()
	if win == nil {
		return
	}
	win.SetTitle(i18n.T("LetsAssist - Log"))
	if entry != nil {
		entry.SetText(joined)
	}
	win.Show()
	uitheme.ConfigureNativeWindow(win)
	win.RequestFocus()
}

func (d *DiagnosticsWindow) Close() {
	d.mu.Lock()
	if d.closed {
		d.mu.Unlock()
		return
	}
	d.closed = true
	if d.unsubLang != nil {
		d.unsubLang()
	}
	win := d.win
	d.win = nil
	d.logEntry = nil
	d.autoScroll = nil
	d.mu.Unlock()

	if win != nil {
		fyne.Do(func() {
			win.SetCloseIntercept(nil)
			win.Close()
		})
	}
}

func (d *DiagnosticsWindow) Clear() {
	d.mu.Lock()
	d.lines = nil
	closed := d.closed
	entry := d.logEntry
	d.mu.Unlock()
	if !closed && entry != nil {
		fyne.Do(func() {
			d.mu.Lock()
			stillClosed := d.closed
			curEntry := d.logEntry
			joined := strings.Join(d.lines, "\n")
			d.mu.Unlock()
			if !stillClosed && curEntry != nil {
				curEntry.SetText(joined)
			}
		})
	}
}

func (d *DiagnosticsWindow) AppendLines(prefix, block string) {
	if strings.TrimSpace(block) == "" {
		return
	}
	d.mu.Lock()
	for _, raw := range strings.Split(strings.ReplaceAll(block, "\r\n", "\n"), "\n") {
		line := strings.TrimRight(raw, "\r")
		if line == "" {
			continue
		}
		if prefix != "" {
			line = "[" + prefix + "] " + line
		}
		d.lines = append(d.lines, line)
	}
	if len(d.lines) > maxDiagnosticLines {
		d.lines = append([]string(nil), d.lines[len(d.lines)-maxDiagnosticLines:]...)
	}
	closed := d.closed
	entry := d.logEntry
	d.mu.Unlock()

	if closed || entry == nil {
		return
	}
	fyne.Do(func() {
		d.mu.Lock()
		if d.closed || d.logEntry == nil {
			d.mu.Unlock()
			return
		}
		curEntry := d.logEntry
		autoChk := d.autoScroll
		lineCount := len(d.lines)
		joined := strings.Join(d.lines, "\n")
		d.mu.Unlock()

		curEntry.SetText(joined)
		if autoChk != nil && autoChk.Checked {
			if lineCount > 0 {
				curEntry.CursorRow = lineCount - 1
			} else {
				curEntry.CursorRow = 0
			}
			curEntry.Refresh()
		}
	})
}
