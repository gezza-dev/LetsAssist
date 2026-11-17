package dialogs

import (
	"context"
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/test"

	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
)

func TestAssistedFileBrowserLayoutAndLanguage(t *testing.T) {
	i18n.SetLanguage("en")
	defer i18n.SetLanguage("en")
	app := test.NewApp()
	defer app.Quit()
	ft := NewFileTransferWindow(t.Context(), app, nil, "Mac", "Windows")
	defer ft.Close()
	if ft.local.title.Text != "Assisted computer: Mac" || ft.remote.title.Text != "Technician computer: Windows" {
		t.Fatal("wrong pane orientation")
	}
	if ft.receiveBtn.Text != "Receive >" || ft.sendBtn.Text != "< Send" || !ft.cancelBtn.Disabled() {
		t.Fatal("wrong initial actions")
	}

	ft.remote.home = `C:\Users\Technician`
	ft.remote.places = []session.FileListItem{{Name: ft.remote.home, Home: true}}
	ft.remote.fill(ft.remote.home, []session.FileListItem{
		{Name: "test1.txt"}, {Name: "Docs", Dir: true}, {Name: "test2.txt"}, {Name: `..\not-a-child`},
	})
	rows := ft.remote.rows
	if len(rows) != 4 || rows[0].path != `C:\Users` || rows[3].path != `C:\Users\Technician\test2.txt` {
		t.Fatalf("unexpected Windows report rows: %+v", rows)
	}
	ft.remote.selectRow(1, 0)
	ft.remote.selectRow(3, fyne.KeyModifierSuper)
	if len(ft.remote.selectedRows()) != 2 {
		t.Fatal("modifier-click did not retain both selected rows")
	}
	i18n.SetLanguage("it")
	if ft.win.Title() != "LetsAssist - Trasferimento file" || ft.local.nameColumn.Text != "Nome" ||
		ft.remote.rows[0].label() != i18n.T("Up one folder") || ft.remote.locations.Selected != i18n.Tf("Home (%s)", ft.remote.home) {
		t.Fatal("the open window did not update in the selected language")
	}
	if len(ft.remote.selectedRows()) != 2 {
		t.Fatal("language change discarded file selection")
	}
	if parentRemotePath("/") != "" || parentRemotePath(`C:\`) != "" || parentRemotePath("/Users") != "/" {
		t.Fatal("incorrect parent of local or remote absolute path")
	}
}

func TestFileBrowserSelectsOnPrimaryMouseDown(t *testing.T) {
	app := test.NewTempApp(t)
	ft := NewFileTransferWindow(t.Context(), app, nil, "Local", "Remote")
	defer ft.Close()

	for _, pane := range []*fileBrowserPane{ft.local, ft.remote} {
		pane.fill("/", []session.FileListItem{{Name: "folder", Dir: true}, {Name: "file.txt"}})
		folder := newFileRowWidget(pane)
		folder.update(0, pane.rows[0], false)
		file := newFileRowWidget(pane)
		file.update(1, pane.rows[1], false)

		folder.MouseDown(&desktop.MouseEvent{Button: desktop.MouseButtonPrimary})
		if selected := pane.selectedRows(); len(selected) != 1 || !selected[0].item.Dir {
			t.Fatalf("remote=%t: folder should be selected before mouse release", pane.remote)
		}
		file.MouseDown(&desktop.MouseEvent{Button: desktop.MouseButtonSecondary})
		if pane.selection[1] {
			t.Fatalf("remote=%t: secondary press changed the selection", pane.remote)
		}
		file.MouseDown(&desktop.MouseEvent{Button: desktop.MouseButtonPrimary, Modifier: fyne.KeyModifierControl})
		file.DoubleTapped(&fyne.PointEvent{})
		if selected := pane.selectedRows(); len(selected) != 2 {
			t.Fatalf("remote=%t: modifier selection should take effect once on press", pane.remote)
		}
	}
}

func TestFileBrowserDisposesWhenNativeWindowCloses(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	ft := NewFileTransferWindow(t.Context(), app, nil, "Mac", "Windows")
	ft.Show()

	var observersRemoved int
	ft.stopWatchingFocus = func() { observersRemoved++ }
	ft.win.Close()
	if !ft.closed || ft.ctx.Err() != context.Canceled || observersRemoved != 1 {
		t.Fatalf("native close left the browser alive: closed=%t err=%v removed=%d", ft.closed, ft.ctx.Err(), observersRemoved)
	}
	ft.Close()
	ft.Show()
	if observersRemoved != 1 {
		t.Fatal("cleanup ran twice after the native window closed")
	}
}

func TestFileBrowserStopsWhenSessionEnds(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	ctx, disconnect := context.WithCancel(t.Context())
	ft := NewFileTransferWindow(ctx, app, nil, "Mac", "Windows")
	defer ft.Close()
	progress := ft.progressBar.Value
	disconnect()
	ft.OnProgress(session.TransferProgress{ID: "late-progress", Transferred: 1, Total: 2})
	ft.Show()
	if ft.shown || ft.progressBar.Value != progress {
		t.Fatal("stale browser callbacks ran after session disconnection")
	}
}
