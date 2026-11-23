package dialogs

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/assets"
	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	uitheme "github.com/LetsAssistProject/letsassist/internal/ui/theme"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
)

const maxQueuedFiles = 100

type queuedFile struct {
	name, source, destination string
	upload                    bool
}

// FileTransferWindow is the assisted-side browser. Its state is owned by the
// Fyne thread, and discards outstanding UI updates when the session closes.
type FileTransferWindow struct {
	win     fyne.Window
	manager *session.FileTransferManager
	ctx     context.Context
	stop    context.CancelFunc

	local, remote *fileBrowserPane
	progressBar   *widget.ProgressBar
	statusLbl     *widget.Label
	pendingList   *widget.List
	cancelBtn     *widgets.ActionButton
	sendBtn       *widgets.ActionButton
	receiveBtn    *widgets.ActionButton

	pending           []queuedFile
	current           *queuedFile
	cancelTransfer    context.CancelFunc
	activeID          string
	progressID        string
	canceledID        string
	progressStart     time.Time
	mutating          bool
	shown             bool
	foreground        bool
	priorityUpdates   chan bool
	stopWatchingFocus func()
	closed            bool
	statusKey         string
	statusDetail      string
	statusArgs        []any
	unsubLanguage     func()
}

func NewFileTransferWindow(parent context.Context, app fyne.App, mgr *session.FileTransferManager, localName, peerName string) *FileTransferWindow {
	win := app.NewWindow(i18n.T("LetsAssist - File transfer"))
	win.SetPadded(false)
	win.SetIcon(assets.AppIconResource)
	ctx, stop := context.WithCancel(parent)
	ft := &FileTransferWindow{win: win, manager: mgr, ctx: ctx, stop: stop, priorityUpdates: make(chan bool, 1)}
	ft.local = newFileBrowserPane(ft, localName, false)
	ft.remote = newFileBrowserPane(ft, peerName, true)

	ft.progressBar = widget.NewProgressBar()
	ft.progressBar.TextFormatter = func() string { return "" }
	ft.statusLbl = widget.NewLabel("")
	ft.statusLbl.Truncation = fyne.TextTruncateEllipsis
	ft.pendingList = widget.NewList(
		func() int { return len(ft.pending) },
		func() fyne.CanvasObject { return widget.NewLabel("") },
		func(id widget.ListItemID, item fyne.CanvasObject) {
			item.(*widget.Label).SetText(ft.pending[id].name)
		},
	)
	ft.cancelBtn = widgets.NewActionButton("", 184, 28, ft.cancel)
	ft.sendBtn = widgets.NewActionButton("", 110, 34, func() { ft.enqueue(ft.remote, ft.local) })
	ft.receiveBtn = widgets.NewActionButton("", 110, 34, func() { ft.enqueue(ft.local, ft.remote) })
	refreshBtn := widgets.NewActionButton("", 110, 34, ft.refresh)
	actions := container.New(fileFormLayout{
		min:    fyne.NewSize(120, 290),
		bounds: []fileControlBounds{{5, 140, 110, 34}, {5, 190, 110, 34}, {5, 250, 110, 34}},
	}, ft.sendBtn, ft.receiveBtn, refreshBtn)
	footer := container.New(fileFormLayout{
		min:    fyne.NewSize(260, 200),
		bounds: []fileControlBounds{{10, 4, -20, 32}, {10, 44, -20, 20}, {10, 76, 184, 28}, {10, 112, -20, 78}},
	}, ft.statusLbl, ft.progressBar, ft.cancelBtn,
		widgets.NewThemedBox("section", fyne.NewSize(200, 78), ft.pendingList))

	panes := container.New(dualFilePaneLayout{}, ft.local.root, actions, ft.remote.root)
	root := container.NewBorder(nil, footer, nil, nil, panes)
	win.SetContent(widgets.NewThemedBox("surface", fyne.NewSize(760, 500), root))
	win.Resize(fyne.NewSize(980, 620))
	win.CenterOnScreen()
	win.SetCloseIntercept(ft.hide)
	win.SetOnClosed(ft.dispose)

	relabel := func() {
		win.SetTitle(i18n.T("LetsAssist - File transfer"))
		ft.sendBtn.SetText(i18n.T("< Send"))
		ft.receiveBtn.SetText(i18n.T("Receive >"))
		refreshBtn.SetText(i18n.T("Refresh"))
		ft.cancelBtn.SetText(i18n.T("Cancel transfer"))
		ft.local.relabel()
		ft.remote.relabel()
		ft.renderStatus()
	}
	ft.setStatus("No file transfer in progress.")
	relabel()
	ft.updateCancel()
	ft.unsubLanguage = i18n.OnLanguageChange(func(string) {
		fyne.Do(func() {
			if ft.ctx.Err() == nil {
				relabel()
			}
		})
	})
	return ft
}

func (ft *FileTransferWindow) Show() {
	if ft.ctx.Err() != nil {
		return
	}
	ft.win.Show()
	uitheme.ConfigureNativeWindow(ft.win)
	ft.win.RequestFocus()
	if !ft.shown {
		ft.shown = true
		ft.refresh()
		if ft.manager != nil {
			go ft.runPriorityUpdates()
		}
	}
	if ft.manager != nil && ft.stopWatchingFocus == nil {
		ft.stopWatchingFocus = trackFileWindowFocus(ft)
	}
}

func (ft *FileTransferWindow) hide() {
	ft.win.Hide()
	ft.setForeground(false)
	if ft.stopWatchingFocus != nil {
		ft.stopWatchingFocus()
		ft.stopWatchingFocus = nil
	}
}

func (ft *FileTransferWindow) Close() {
	if ft.closed {
		return
	}
	ft.dispose()
	ft.win.Close()
}

// The native window can also close through App.Quit, bypassing its close intercept.
func (ft *FileTransferWindow) dispose() {
	if ft.closed {
		return
	}
	ft.closed = true
	ft.stop()
	if ft.stopWatchingFocus != nil {
		ft.stopWatchingFocus()
		ft.stopWatchingFocus = nil
	}
	ft.unsubLanguage()
}

func (ft *FileTransferWindow) refresh() {
	ft.local.browse(ft.local.path)
	ft.remote.browse(ft.remote.path)
}

func (ft *FileTransferWindow) setStatus(key string, args ...any) {
	ft.statusKey, ft.statusArgs, ft.statusDetail = key, args, ""
	ft.renderStatus()
}

func (ft *FileTransferWindow) renderStatus() {
	if ft.statusDetail != "" {
		ft.statusLbl.SetText(i18n.T(ft.statusKey) + ft.statusDetail)
		return
	}
	ft.statusLbl.SetText(i18n.Tf(ft.statusKey, ft.statusArgs...))
}

func (ft *FileTransferWindow) setStatusDetail(key, detail string) {
	ft.statusKey, ft.statusArgs, ft.statusDetail = key, nil, detail
	ft.renderStatus()
}

func (ft *FileTransferWindow) updateCancel() {
	if ft.current != nil || len(ft.pending) > 0 || ft.activeID != "" {
		ft.cancelBtn.Enable()
	} else {
		ft.cancelBtn.Disable()
	}
}

func (ft *FileTransferWindow) cancel() {
	ft.pending = nil
	ft.pendingList.Refresh()
	if ft.cancelTransfer != nil {
		ft.cancelTransfer()
	} else if ft.activeID != "" && ft.manager != nil {
		id := ft.activeID
		go ft.manager.CancelTransfer(ft.ctx, id)
	}
	ft.canceledID = ft.activeID
	ft.activeID, ft.progressID = "", ""
	ft.progressBar.SetValue(0)
	ft.setStatus("File transfer canceled.")
	ft.updateCancel()
}

func (ft *FileTransferWindow) OnProgress(p session.TransferProgress) {
	if ft.ctx.Err() != nil {
		return
	}
	fyne.Do(func() {
		if ft.ctx.Err() != nil {
			return
		}
		if p.ID != "" && p.ID == ft.canceledID {
			return
		}
		if ft.progressID != p.ID {
			ft.progressStart = time.Now()
			ft.progressID = p.ID
		}
		if p.Total > 0 {
			ft.progressBar.SetValue(float64(p.Transferred) / float64(p.Total))
		}
		switch {
		case p.Err != nil:
			ft.activeID = ""
			ft.setStatusDetail("File operation failed: ", i18n.T(p.Err.Error()))
			if ft.current == nil {
				ft.startNextTransfer()
			}
		case p.Done:
			ft.activeID = ""
			if ft.current == nil {
				ft.complete(p.Upload, p.FinalName)
				ft.refresh()
				ft.startNextTransfer()
			}
		default:
			ft.activeID = p.ID
			seconds := max(1.0, time.Since(ft.progressStart).Seconds())
			ft.setStatus("%d / %d bytes | %.1f KB/s", p.Transferred, p.Total, float64(p.Transferred)/1024/seconds)
		}
		ft.updateCancel()
	})
}

func (ft *FileTransferWindow) enqueue(source, dest *fileBrowserPane) {
	if ft.manager == nil || ft.ctx.Err() != nil {
		return
	}
	if ft.mutating {
		ft.setStatus("Wait for the current file operation to finish.")
		return
	}
	if dest.path == "" || dest.loading {
		ft.setStatus("Select a destination folder in the other pane.")
		return
	}
	count := 0
	for _, row := range source.selectedRows() {
		if row.item.Dir || len(ft.pending) >= maxQueuedFiles {
			continue
		}
		ft.pending = append(ft.pending, queuedFile{row.label(), row.path, dest.path, !source.remote})
		count++
	}
	if count == 0 {
		ft.setStatus("Select one or more files. Folder transfers are not supported yet.")
		return
	}
	ft.setStatus("%d file(s) queued.", count)
	ft.startNextTransfer()
}

func (ft *FileTransferWindow) startNextTransfer() {
	ft.pendingList.Refresh()
	ft.updateCancel()
	if ft.ctx.Err() != nil || ft.current != nil || ft.activeID != "" || len(ft.pending) == 0 {
		return
	}
	job := ft.pending[0]
	ft.pending = ft.pending[1:]
	ft.pendingList.Refresh()
	ft.current = &job
	ctx, cancel := context.WithCancel(ft.ctx)
	ft.cancelTransfer = cancel
	ft.updateCancel()
	ft.progressBar.SetValue(0)
	ft.setStatus("Opening file...")
	go func() {
		defer cancel()
		// Keep the outcome before releasing the operation context.
		var finalName string
		var err error
		if job.upload {
			finalName, err = ft.manager.UploadFile(ctx, job.source, job.destination)
		} else {
			finalName, err = ft.manager.DownloadFile(ctx, job.source, job.destination)
		}
		fyne.Do(func() {
			if ft.ctx.Err() != nil {
				return
			}
			ft.current, ft.cancelTransfer = nil, nil
			ft.activeID, ft.progressID = "", ""
			if errors.Is(err, context.Canceled) {
				ft.setStatus("File transfer canceled.")
			} else if err != nil {
				ft.setStatusDetail("File operation failed: ", i18n.T(err.Error()))
			} else {
				ft.complete(job.upload, finalName)
				ft.refresh()
			}
			ft.startNextTransfer()
		})
	}()
}

func (ft *FileTransferWindow) complete(upload bool, name string) {
	ft.progressBar.SetValue(1)
	if upload {
		ft.setStatusDetail("File sent successfully: ", name)
	} else {
		ft.setStatusDetail("File received and verified: ", name)
	}
}

func (ft *FileTransferWindow) setForeground(active bool) {
	if ft.ctx.Err() != nil || ft.foreground == active || ft.manager == nil {
		return
	}
	ft.foreground = active
	select {
	case <-ft.priorityUpdates:
	default:
	}
	ft.priorityUpdates <- active
}

func (ft *FileTransferWindow) runPriorityUpdates() {
	for {
		select {
		case <-ft.ctx.Done():
			return
		case active := <-ft.priorityUpdates:
			ctx, cancel := context.WithTimeout(ft.ctx, 2*time.Second)
			_ = ft.manager.SetPriorityForeground(ctx, active)
			cancel()
		}
	}
}

type fileControlBounds struct{ x, y, width, height float32 }

type fileFormLayout struct {
	min    fyne.Size
	bounds []fileControlBounds
}

func (l fileFormLayout) MinSize([]fyne.CanvasObject) fyne.Size { return l.min }
func (l fileFormLayout) Layout(objects []fyne.CanvasObject, size fyne.Size) {
	for i, object := range objects {
		b := l.bounds[i]
		if b.width <= 0 {
			b.width += size.Width
		}
		object.Move(fyne.NewPos(b.x, b.y))
		object.Resize(fyne.NewSize(b.width, b.height))
	}
}

type dualFilePaneLayout struct{}

func (dualFilePaneLayout) Layout(objects []fyne.CanvasObject, size fyne.Size) {
	const actionsWidth = 120
	side := (size.Width - actionsWidth) / 2
	objects[0].Move(fyne.NewPos(0, 0))
	objects[0].Resize(fyne.NewSize(side, size.Height))
	objects[1].Move(fyne.NewPos(side, 0))
	objects[1].Resize(fyne.NewSize(actionsWidth, size.Height))
	objects[2].Move(fyne.NewPos(side+actionsWidth, 0))
	objects[2].Resize(fyne.NewSize(size.Width-side-actionsWidth, size.Height))
}

func (dualFilePaneLayout) MinSize(objs []fyne.CanvasObject) fyne.Size {
	side := max(objs[0].MinSize().Width, objs[2].MinSize().Width)
	return fyne.NewSize(side*2+objs[1].MinSize().Width, objs[1].MinSize().Height)
}

func formatFileSize(bytes int64) string {
	switch {
	case bytes < 1024:
		return fmt.Sprintf("%d B", bytes)
	case bytes < 1024*1024:
		return trimFileSize(float64(bytes)/1024) + " KB"
	case bytes < 1024*1024*1024:
		return trimFileSize(float64(bytes)/(1024*1024)) + " MB"
	default:
		return trimFileSize(float64(bytes)/(1024*1024*1024)) + " GB"
	}
}

func trimFileSize(value float64) string {
	return strings.TrimRight(strings.TrimRight(fmt.Sprintf("%.2f", value), "0"), ".")
}
