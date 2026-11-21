package dialogs

import (
	"strings"
	"sync/atomic"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/layout"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
)

func isValidPasswordAlphabet(s string) bool {
	for i := 0; i < len(s); i++ {
		c := s[i]
		if c == 'l' {
			return false
		}
		if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') {
			continue
		}
		return false
	}
	return true
}

// ShowPasswordPrompt displays a modal prompt matching PasswordPromptForm.lfm asking
// the Assistant for the Receiver's 8-character one-time password. It returns
// a function to dismiss the prompt if the connection closes while it is open.
func ShowPasswordPrompt(
	parent fyne.Window,
	_ string,
	onSubmit func(password string),
	onCancel func(),
) func() {
	prompt := widget.NewLabel(i18n.T("Enter the One-time password shown on the remote machine"))
	prompt.Alignment = fyne.TextAlignCenter
	prompt.Wrapping = fyne.TextWrapWord

	passwordField := widgets.NewCenteredPassword()
	entry := passwordField.Entry()
	hintLbl := widget.NewLabel("")
	hintLbl.Alignment = fyne.TextAlignCenter
	hintLbl.Wrapping = fyne.TextWrapWord

	var dlg *dialog.CustomDialog
	var submitted atomic.Bool

	confirmFn := func() {
		pw := strings.TrimSpace(entry.Text)
		if len(pw) != 8 || !isValidPasswordAlphabet(pw) {
			return
		}
		if !submitted.CompareAndSwap(false, true) {
			return
		}
		if dlg != nil {
			dlg.Hide()
		}
		if onSubmit != nil {
			onSubmit(pw)
		}
	}

	cancelFn := func() {
		if !submitted.CompareAndSwap(false, true) {
			return
		}
		if dlg != nil {
			dlg.Hide()
		}
		if onCancel != nil {
			onCancel()
		}
	}

	confirmBtn := widgets.NewActionButton(i18n.T("Connect"), 115, 34, confirmFn)
	confirmBtn.Disable()
	cancelBtn := widgets.NewActionButton(i18n.T("Cancel"), 115, 34, cancelFn)

	entry.OnChanged = func(s string) {
		passwordField.Refresh()
		trimmed := strings.TrimSpace(s)
		switch {
		case trimmed == "":
			hintLbl.SetText("")
			confirmBtn.Disable()
		case !isValidPasswordAlphabet(trimmed):
			hintLbl.SetText(i18n.T(`Use lowercase letters and numbers only. The letter "l" is not allowed.`))
			confirmBtn.Disable()
		case len(trimmed) != 8:
			hintLbl.SetText(i18n.T("Enter all 8 characters."))
			confirmBtn.Disable()
		default:
			hintLbl.SetText("")
			confirmBtn.Enable()
		}
	}
	entry.OnSubmitted = func(_ string) {
		confirmFn()
	}

	fieldRow := container.NewCenter(passwordField)
	btnRow := container.NewHBox(
		layout.NewSpacer(),
		cancelBtn,
		container.NewGridWrap(fyne.NewSize(10, 1), layout.NewSpacer()),
		confirmBtn,
		layout.NewSpacer(),
	)

	body := container.NewVBox(
		prompt,
		container.NewGridWrap(fyne.NewSize(1, 6), layout.NewSpacer()),
		fieldRow,
		container.NewGridWrap(fyne.NewSize(1, 10), layout.NewSpacer()),
		btnRow,
		hintLbl,
	)

	dlg = dialog.NewCustomWithoutButtons(
		i18n.T(i18n.OneTimePassword),
		container.NewPadded(body),
		parent,
	)
	dlg.SetOnClosed(cancelFn)
	dlg.Resize(fyne.NewSize(430, 235))
	dlg.Show()
	if parent != nil && parent.Canvas() != nil {
		passwordField.Focus(parent.Canvas())
	}
	return func() {
		if submitted.CompareAndSwap(false, true) {
			fyne.Do(func() {
				if dlg != nil {
					dlg.Hide()
				}
			})
		}
	}
}
