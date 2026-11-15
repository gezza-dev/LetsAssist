//go:build !darwin || !cgo

package dialogs

func trackFileWindowFocus(ft *FileTransferWindow) func() {
	ft.setForeground(true)
	return nil
}
