package dialogs

import (
	"context"
	"fmt"
	"path/filepath"
	"sync"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/layout"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/assets"
	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
)

// FileTransferWindow implements the dual-pane Local <-> Remote file browser matching FileTransferForm.lfm.
type FileTransferWindow struct {
	win     fyne.Window
	manager *session.FileTransferManager

	mu            sync.Mutex
	localPath     string
	remotePath    string
	localItems    []session.FileListItem
	remoteItems   []session.FileListItem
	localSel      int
	remoteSel     int
	showHidden    bool
	activeTransID string

	localPathLbl  *widget.Label
	remotePathLbl *widget.Label
	localList     *widget.List
	remoteList    *widget.List
	progressBar   *widget.ProgressBar
	statusLbl     *widget.Label
	cancelBtn     *widgets.ActionButton
}

func NewFileTransferWindow(app fyne.App, mgr *session.FileTransferManager) *FileTransferWindow {
	win := app.NewWindow(i18n.T("LetsAssist - File transfer"))
	win.SetIcon(assets.AppIconResource)
	win.Resize(fyne.NewSize(980, 620))

	ft := &FileTransferWindow{
		win:       win,
		manager:   mgr,
		localSel:  -1,
		remoteSel: -1,
	}
	ft.buildUI()
	win.SetCloseIntercept(func() { win.Hide() })
	return ft
}

func (ft *FileTransferWindow) Show() {
	ft.win.SetTitle(i18n.T("LetsAssist - File transfer"))
	ft.win.Show()
	ft.win.RequestFocus()
	go ft.refreshLocal()
	go ft.refreshRemote()
}

func (ft *FileTransferWindow) OnProgress(p session.TransferProgress) {
	ft.mu.Lock()
	if !p.Done && p.Err == nil {
		ft.activeTransID = p.ID
	} else if ft.activeTransID == p.ID {
		ft.activeTransID = ""
	}
	ft.mu.Unlock()

	var ratio float64
	if p.Total > 0 {
		ratio = float64(p.Transferred) / float64(p.Total)
	}
	var status string
	switch {
	case p.Err != nil:
		status = fmt.Sprintf("%s: %v", p.Name, p.Err)
	case p.Done:
		status = fmt.Sprintf("%s → %s (OK)", p.Name, p.FinalName)
		go ft.refreshLocal()
		go ft.refreshRemote()
	default:
		status = fmt.Sprintf("%s — %s / %s", p.Name, formatBytes(p.Transferred), formatBytes(p.Total))
	}

	fyne.Do(func() {
		ft.progressBar.SetValue(ratio)
		ft.statusLbl.SetText(status)
		ft.cancelBtn.Disable()
		if !p.Done && p.Err == nil {
			ft.cancelBtn.Enable()
		}
	})
}

func (ft *FileTransferWindow) buildUI() {
	ft.localPathLbl = widget.NewLabel("/")
	ft.localPathLbl.Truncation = fyne.TextTruncateEllipsis
	ft.remotePathLbl = widget.NewLabel("/")
	ft.remotePathLbl.Truncation = fyne.TextTruncateEllipsis

	ft.localList = widget.NewList(
		func() int {
			ft.mu.Lock()
			defer ft.mu.Unlock()
			return len(ft.localItems)
		},
		func() fyne.CanvasObject {
			return widget.NewLabel("item")
		},
		func(id widget.ListItemID, obj fyne.CanvasObject) {
			ft.mu.Lock()
			var txt string
			if id >= 0 && id < len(ft.localItems) {
				txt = formatFileListItem(ft.localItems[id])
			}
			ft.mu.Unlock()
			obj.(*widget.Label).SetText(txt)
		},
	)
	ft.localList.OnSelected = func(id widget.ListItemID) {
		ft.mu.Lock()
		ft.localSel = id
		var enterDir string
		if id >= 0 && id < len(ft.localItems) && ft.localItems[id].Dir && (ft.localItems[id].Home || ft.localItems[id].Drive) {
			enterDir = ft.localItems[id].Name
		}
		ft.mu.Unlock()
		if enterDir != "" {
			ft.setLocalPath(enterDir)
		}
	}

	ft.remoteList = widget.NewList(
		func() int {
			ft.mu.Lock()
			defer ft.mu.Unlock()
			return len(ft.remoteItems)
		},
		func() fyne.CanvasObject {
			return widget.NewLabel("item")
		},
		func(id widget.ListItemID, obj fyne.CanvasObject) {
			ft.mu.Lock()
			var txt string
			if id >= 0 && id < len(ft.remoteItems) {
				txt = formatFileListItem(ft.remoteItems[id])
			}
			ft.mu.Unlock()
			obj.(*widget.Label).SetText(txt)
		},
	)
	ft.remoteList.OnSelected = func(id widget.ListItemID) {
		ft.mu.Lock()
		ft.remoteSel = id
		var enterDir string
		if id >= 0 && id < len(ft.remoteItems) && ft.remoteItems[id].Dir && (ft.remoteItems[id].Home || ft.remoteItems[id].Drive) {
			enterDir = ft.remoteItems[id].Name
		}
		ft.mu.Unlock()
		if enterDir != "" {
			ft.setRemotePath(enterDir)
		}
	}

	localHomeBtn := widget.NewButton("⌂", func() { ft.setLocalPath("") })
	localUpBtn := widget.NewButton("↑", func() {
		ft.mu.Lock()
		lp := ft.localPath
		ft.mu.Unlock()
		if lp == "" {
			return
		}
		parent := filepath.Dir(lp)
		if parent == lp {
			ft.setLocalPath("")
		} else {
			ft.setLocalPath(parent)
		}
	})
	localOpenBtn := widget.NewButton(i18n.T("Open"), func() {
		ft.mu.Lock()
		lp := ft.localPath
		sel := ft.localSel
		var it session.FileListItem
		ok := sel >= 0 && sel < len(ft.localItems)
		if ok {
			it = ft.localItems[sel]
		}
		ft.mu.Unlock()
		if ok && it.Dir {
			if lp == "" {
				ft.setLocalPath(it.Name)
			} else {
				ft.setLocalPath(filepath.Join(lp, it.Name))
			}
		}
	})

	remoteHomeBtn := widget.NewButton("⌂", func() { ft.setRemotePath("") })
	remoteUpBtn := widget.NewButton("↑", func() {
		ft.mu.Lock()
		rp := ft.remotePath
		ft.mu.Unlock()
		if rp == "" {
			return
		}
		ft.setRemotePath(parentRemotePath(rp))
	})
	remoteOpenBtn := widget.NewButton(i18n.T("Open"), func() {
		ft.mu.Lock()
		rp := ft.remotePath
		sel := ft.remoteSel
		var it session.FileListItem
		ok := sel >= 0 && sel < len(ft.remoteItems)
		if ok {
			it = ft.remoteItems[sel]
		}
		ft.mu.Unlock()
		if ok && it.Dir {
			if rp == "" {
				ft.setRemotePath(it.Name)
			} else {
				ft.setRemotePath(joinRemotePath(rp, it.Name))
			}
		}
	})

	mkdirBtn := widget.NewButton(i18n.T("New folder"), func() {
		ft.promptRemoteMkdir()
	})
	delBtn := widget.NewButton(i18n.T("Delete"), func() {
		go ft.deleteRemoteSelected()
	})

	// Center action column matching FileTransferForm.lfm (Send / Receive / Refresh)
	sendBtn := widgets.NewActionButton(i18n.T("Send >"), 112, 34, func() {
		go ft.uploadSelected()
	})
	recvBtn := widgets.NewActionButton(i18n.T("< Receive"), 112, 34, func() {
		go ft.downloadSelected()
	})
	refreshBtn := widgets.NewActionButton(i18n.T("Refresh"), 112, 34, func() {
		go ft.refreshLocal()
		go ft.refreshRemote()
	})

	hiddenChk := widgets.NewLabeledCheck(i18n.T("Show hidden files"), false, func(v bool) {
		ft.mu.Lock()
		ft.showHidden = v
		ft.mu.Unlock()
		go ft.refreshLocal()
		go ft.refreshRemote()
	})

	fgChk := widgets.NewLabeledCheck(i18n.T("Foreground priority"), false, func(v bool) {
		if ft.manager != nil {
			go func() { _ = ft.manager.SetPriorityForeground(context.Background(), v) }()
		}
	})

	ft.progressBar = widget.NewProgressBar()
	ft.statusLbl = widget.NewLabel(i18n.T("No file transfer in progress."))
	ft.cancelBtn = widgets.NewActionButton(i18n.T("Cancel transfer"), 165, 30, func() {
		ft.mu.Lock()
		id := ft.activeTransID
		ft.mu.Unlock()
		if id != "" && ft.manager != nil {
			ft.manager.CancelTransfer(context.Background(), id)
		}
	})
	ft.cancelBtn.Disable()

	localHeader := container.NewVBox(
		widget.NewLabelWithStyle(i18n.T("Technician computer"), fyne.TextAlignLeading, fyne.TextStyle{Bold: true}),
		container.NewBorder(nil, nil, container.NewHBox(localHomeBtn, localUpBtn, localOpenBtn), nil, ft.localPathLbl),
	)
	remoteHeader := container.NewVBox(
		widget.NewLabelWithStyle(i18n.T("Assisted computer"), fyne.TextAlignLeading, fyne.TextStyle{Bold: true}),
		container.NewBorder(nil, nil, container.NewHBox(remoteHomeBtn, remoteUpBtn, remoteOpenBtn), container.NewHBox(mkdirBtn, delBtn), ft.remotePathLbl),
	)

	leftListBox := widgets.NewThemedBox("section", fyne.NewSize(200, 200), ft.localList)
	rightListBox := widgets.NewThemedBox("section", fyne.NewSize(200, 200), ft.remoteList)

	leftPane := container.NewBorder(localHeader, nil, nil, nil, leftListBox)
	rightPane := container.NewBorder(remoteHeader, nil, nil, nil, rightListBox)

	centerActions := container.NewVBox(
		layout.NewSpacer(),
		sendBtn,
		container.NewGridWrap(fyne.NewSize(1, 8), layout.NewSpacer()),
		recvBtn,
		container.NewGridWrap(fyne.NewSize(1, 14), layout.NewSpacer()),
		refreshBtn,
		layout.NewSpacer(),
	)

	panes := container.New(
		&dualFilePaneLayout{},
		leftPane,
		container.NewPadded(centerActions),
		rightPane,
	)

	footerRule := widgets.NewThemedBox("divider", fyne.NewSize(10, 1), nil)
	bottomBar := container.NewVBox(
		footerRule,
		container.NewPadded(container.NewVBox(
			container.NewBorder(nil, nil, container.NewHBox(hiddenChk, fgChk), ft.cancelBtn, ft.statusLbl),
			ft.progressBar,
		)),
	)

	root := container.NewBorder(nil, bottomBar, nil, nil, container.NewPadded(panes))
	ft.win.SetContent(widgets.NewThemedBox("surface", fyne.NewSize(600, 400), root))
}

type dualFilePaneLayout struct{}

func (dualFilePaneLayout) Layout(objs []fyne.CanvasObject, sz fyne.Size) {
	if len(objs) < 3 {
		return
	}
	midW := objs[1].MinSize().Width
	if midW < 126 {
		midW = 126
	}
	sideW := (sz.Width - midW) / 2
	if sideW < 100 {
		sideW = 100
	}
	objs[0].Move(fyne.NewPos(0, 0))
	objs[0].Resize(fyne.NewSize(sideW, sz.Height))

	objs[1].Move(fyne.NewPos(sideW, 0))
	objs[1].Resize(fyne.NewSize(midW, sz.Height))

	objs[2].Move(fyne.NewPos(sideW+midW, 0))
	objs[2].Resize(fyne.NewSize(sz.Width-(sideW+midW), sz.Height))
}

func (dualFilePaneLayout) MinSize(_ []fyne.CanvasObject) fyne.Size {
	return fyne.NewSize(640, 320)
}

func (ft *FileTransferWindow) setLocalPath(p string) {
	ft.mu.Lock()
	ft.localPath = p
	ft.localSel = -1
	ft.mu.Unlock()
	go ft.refreshLocal()
}

func (ft *FileTransferWindow) setRemotePath(p string) {
	ft.mu.Lock()
	ft.remotePath = p
	ft.remoteSel = -1
	ft.mu.Unlock()
	go ft.refreshRemote()
}

func (ft *FileTransferWindow) refreshLocal() {
	ft.mu.Lock()
	lp := ft.localPath
	hidden := ft.showHidden
	ft.mu.Unlock()

	var all []session.FileListItem
	off := 0
	for {
		page, next, err := session.ListLocalDirectory(lp, off, hidden)
		if err != nil {
			break
		}
		all = append(all, page...)
		if next < 0 || next <= off {
			break
		}
		off = next
	}
	ft.mu.Lock()
	ft.localItems = all
	ft.mu.Unlock()

	disp := lp
	if disp == "" {
		disp = i18n.T("Locations")
	}
	fyne.Do(func() {
		ft.localPathLbl.SetText(disp)
		ft.localList.UnselectAll()
		ft.localList.Refresh()
	})
}

func (ft *FileTransferWindow) refreshRemote() {
	if ft.manager == nil {
		return
	}
	ft.mu.Lock()
	rp := ft.remotePath
	hidden := ft.showHidden
	ft.mu.Unlock()

	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	items, err := ft.manager.ListDirectory(ctx, rp, hidden)
	if err != nil {
		fyne.Do(func() { ft.statusLbl.SetText(err.Error()) })
		return
	}
	ft.mu.Lock()
	ft.remoteItems = items
	ft.mu.Unlock()

	disp := rp
	if disp == "" {
		disp = i18n.T("Locations")
	}
	fyne.Do(func() {
		ft.remotePathLbl.SetText(disp)
		ft.remoteList.UnselectAll()
		ft.remoteList.Refresh()
	})
}

func (ft *FileTransferWindow) uploadSelected() {
	if ft.manager == nil {
		return
	}
	ft.mu.Lock()
	lp, rp := ft.localPath, ft.remotePath
	sel := ft.localSel
	if lp == "" || rp == "" || sel < 0 || sel >= len(ft.localItems) || ft.localItems[sel].Dir {
		ft.mu.Unlock()
		return
	}
	src := filepath.Join(lp, ft.localItems[sel].Name)
	ft.mu.Unlock()

	if _, err := ft.manager.UploadFile(context.Background(), src, rp); err != nil {
		fyne.Do(func() { ft.statusLbl.SetText(err.Error()) })
	}
}

func (ft *FileTransferWindow) downloadSelected() {
	if ft.manager == nil {
		return
	}
	ft.mu.Lock()
	lp, rp := ft.localPath, ft.remotePath
	sel := ft.remoteSel
	if lp == "" || rp == "" || sel < 0 || sel >= len(ft.remoteItems) || ft.remoteItems[sel].Dir {
		ft.mu.Unlock()
		return
	}
	src := joinRemotePath(rp, ft.remoteItems[sel].Name)
	ft.mu.Unlock()

	if _, err := ft.manager.DownloadFile(context.Background(), src, lp); err != nil {
		fyne.Do(func() { ft.statusLbl.SetText(err.Error()) })
	}
}

func (ft *FileTransferWindow) promptRemoteMkdir() {
	ft.mu.Lock()
	rp := ft.remotePath
	ft.mu.Unlock()
	if rp == "" || ft.manager == nil {
		return
	}
	entry := widget.NewEntry()
	dialog.ShowCustomConfirm(
		i18n.T("New folder"),
		i18n.T("Create"),
		i18n.T("Cancel"),
		entry,
		func(ok bool) {
			if !ok || entry.Text == "" {
				return
			}
			go func(name string) {
				if err := ft.manager.CreateDirectory(context.Background(), rp, name); err != nil {
					fyne.Do(func() { ft.statusLbl.SetText(err.Error()) })
					return
				}
				ft.refreshRemote()
			}(entry.Text)
		},
		ft.win,
	)
}

func (ft *FileTransferWindow) deleteRemoteSelected() {
	if ft.manager == nil {
		return
	}
	ft.mu.Lock()
	rp := ft.remotePath
	sel := ft.remoteSel
	if rp == "" || sel < 0 || sel >= len(ft.remoteItems) {
		ft.mu.Unlock()
		return
	}
	targetName := ft.remoteItems[sel].Name
	ft.mu.Unlock()

	if err := ft.manager.DeleteEntries(context.Background(), rp, []string{targetName}); err != nil {
		fyne.Do(func() { ft.statusLbl.SetText(err.Error()) })
		return
	}
	ft.refreshRemote()
}

func joinRemotePath(parent, child string) string {
	if len(parent) >= 2 && parent[1] == ':' {
		if parent[len(parent)-1] == '\\' || parent[len(parent)-1] == '/' {
			return parent + child
		}
		return parent + `\` + child
	}
	if parent == "/" {
		return "/" + child
	}
	return parent + "/" + child
}

func parentRemotePath(p string) string {
	if len(p) >= 2 && p[1] == ':' {
		if len(p) <= 3 {
			return ""
		}
		for i := len(p) - 1; i >= 2; i-- {
			if p[i] == '\\' || p[i] == '/' {
				if i == 2 {
					return p[:3]
				}
				return p[:i]
			}
		}
		return ""
	}
	if p == "/" {
		return ""
	}
	for i := len(p) - 1; i >= 0; i-- {
		if p[i] == '/' {
			if i == 0 {
				return "/"
			}
			return p[:i]
		}
	}
	return ""
}

func formatFileListItem(it session.FileListItem) string {
	label := it.Display
	if label == "" {
		label = it.Name
	}
	if it.Dir {
		return "📁 " + label
	}
	return fmt.Sprintf("📄 %s  (%s)", label, formatBytes(it.Size))
}

func formatBytes(b int64) string {
	const unit = 1024
	if b < unit {
		return fmt.Sprintf("%d B", b)
	}
	div, exp := int64(unit), 0
	for n := b / unit; n >= unit; n /= unit {
		div *= unit
		exp++
	}
	return fmt.Sprintf("%.1f %ciB", float64(b)/float64(div), "KMGTPE"[exp])
}
