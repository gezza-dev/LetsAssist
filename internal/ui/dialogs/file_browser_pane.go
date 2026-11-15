package dialogs

import (
	"context"
	"errors"
	"image/color"
	"strings"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/theme"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
	"github.com/LetsAssistProject/letsassist/internal/ui/widgets"
)

type browserRow struct {
	path   string
	item   session.FileListItem
	parent bool
}

func (r browserRow) label() string {
	switch {
	case r.parent:
		return i18n.T("Up one folder")
	case r.item.Display != "":
		return r.item.Display
	default:
		return r.item.Name
	}
}

type fileBrowserPane struct {
	window        *FileTransferWindow
	remote        bool
	name          string
	path, home    string
	places        []session.FileListItem
	homeFolders   []session.FileListItem
	rows          []browserRow
	selection     map[int]bool
	anchor        int
	listingCancel context.CancelFunc
	listingRev    uint64
	loading       bool

	root                                 *fyne.Container
	title, pathLabel, size, nameColumn   *widget.Label
	locations                            *widget.Select
	hidden                               *widget.Check
	homeBtn, upBtn, createBtn, deleteBtn *widget.Button
	list                                 *widget.List
}

func newFileBrowserPane(window *FileTransferWindow, name string, remote bool) *fileBrowserPane {
	p := &fileBrowserPane{window: window, name: name, remote: remote, anchor: -1}
	p.title = widget.NewLabel("")
	p.title.Truncation = fyne.TextTruncateEllipsis
	p.pathLabel = widget.NewLabel("")
	p.pathLabel.Wrapping = fyne.TextWrapWord

	p.homeBtn = fileIconButton(theme.HomeIcon(), func() { p.browse(p.home) })
	p.upBtn = fileIconButton(theme.MoveUpIcon(), func() {
		if parent := parentRemotePath(p.path); parent != "" {
			p.browse(parent)
		}
	})
	p.createBtn = fileIconButton(theme.FolderNewIcon(), p.promptFolder)
	p.deleteBtn = fileIconButton(theme.DeleteIcon(), p.promptDelete)
	p.locations = widget.NewSelect(nil, nil)
	p.locations.PlaceHolder = " "
	p.hidden = widget.NewCheck("", func(bool) { p.browse(p.path) })
	p.nameColumn = widget.NewLabel("")
	p.size = widget.NewLabel("")
	p.size.Alignment = fyne.TextAlignTrailing
	sizeColumn := container.NewGridWrap(fyne.NewSize(110, 28), p.size)
	columns := container.NewBorder(nil, nil, nil, sizeColumn, p.nameColumn)

	p.list = widget.NewList(
		func() int { return len(p.rows) },
		func() fyne.CanvasObject { return newFileRowWidget(p) },
		func(id widget.ListItemID, object fyne.CanvasObject) {
			object.(*fileRowWidget).update(id, p.rows[id], p.selection[id])
		},
	)
	p.list.HideSeparators = true
	iconPair := func(first, second *widget.Button) fyne.CanvasObject {
		return container.NewHBox(
			container.NewGridWrap(fyne.NewSize(32, 34), first),
			container.NewGridWrap(fyne.NewSize(32, 34), second),
		)
	}
	navigation := container.NewBorder(nil, nil, iconPair(p.homeBtn, p.upBtn), nil, p.locations)
	actions := container.NewBorder(nil, nil, iconPair(p.createBtn, p.deleteBtn), p.hidden)
	header := container.New(fileFormLayout{
		min:    fyne.NewSize(240, 132),
		bounds: []fileControlBounds{{0, 0, 0, 38}, {0, 44, 0, 36}, {0, 92, 0, 34}},
	}, p.title, navigation, actions)
	list := widgets.NewThemedBox("section", fyne.NewSize(120, 80), container.NewBorder(columns, nil, nil, nil, p.list))
	path := container.New(fileFormLayout{
		min:    fyne.NewSize(100, 40),
		bounds: []fileControlBounds{{0, 0, 0, 40}},
	}, p.pathLabel)
	p.root = container.NewPadded(container.NewBorder(header, path, nil, nil, list))
	return p
}

func fileIconButton(icon fyne.Resource, tapped func()) *widget.Button {
	b := widget.NewButtonWithIcon("", icon, tapped)
	b.Importance = widget.LowImportance
	return b
}

func (p *fileBrowserPane) relabel() {
	role, namedRole := "Assisted computer", "Assisted computer: %s"
	if p.remote {
		role, namedRole = "Technician computer", "Technician computer: %s"
	}
	if p.name == "" {
		p.title.SetText(i18n.T(role))
	} else {
		p.title.SetText(i18n.Tf(namedRole, p.name))
	}
	p.hidden.SetText(i18n.T("Show hidden files"))
	p.nameColumn.SetText(i18n.T("Name"))
	p.size.SetText(i18n.T("Size"))
	p.updatePlaces()
	p.list.Refresh()
}

func (p *fileBrowserPane) browse(path string) {
	ft := p.window
	if ft.ctx.Err() != nil || (p.remote && ft.manager == nil) {
		return
	}
	if p.listingCancel != nil {
		p.listingCancel()
	}
	p.listingRev++
	rev := p.listingRev
	ctx, cancel := context.WithTimeout(ft.ctx, 15*time.Second)
	p.listingCancel = cancel
	p.loading = true
	hidden := p.hidden.Checked
	go func() {
		defer cancel()
		items, err := p.listDirectory(ctx, path, hidden)
		fyne.Do(func() {
			if ft.ctx.Err() != nil || rev != p.listingRev {
				return
			}
			p.loading = false
			if err != nil {
				switch {
				case errors.Is(err, context.DeadlineExceeded):
					ft.setStatus("Folder listing timed out. Refresh to retry.")
				case p.remote:
					ft.setStatus("Remote folder is unavailable.")
				default:
					ft.setStatusDetail("File operation failed: ", i18n.T(err.Error()))
				}
				return
			}
			if path == "" {
				p.places = items
				for _, entry := range items {
					if entry.Home && entry.Name != "" {
						p.home = entry.Name
						p.updatePlaces()
						p.browse(p.home)
						return
					}
				}
			}
			p.fill(path, items)
		})
	}()
}

func (p *fileBrowserPane) listDirectory(ctx context.Context, path string, hidden bool) ([]session.FileListItem, error) {
	if p.remote {
		return p.window.manager.ListDirectory(ctx, path, hidden)
	}
	var items []session.FileListItem
	for offset := 0; ; {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		page, next, err := session.ListLocalDirectory(path, offset, hidden)
		if err != nil {
			return nil, err
		}
		items = append(items, page...)
		if next <= offset {
			return items, nil
		}
		offset = next
	}
}

func (p *fileBrowserPane) fill(path string, items []session.FileListItem) {
	p.path = path
	p.rows = nil
	p.selection, p.anchor = nil, -1
	if path != "" && path == p.home {
		p.homeFolders = nil
	}
	if parent := parentRemotePath(path); parent != "" && parent != path {
		p.rows = append(p.rows, browserRow{path: parent, item: session.FileListItem{Dir: true}, parent: true})
	}
	for _, entry := range items {
		fullPath := entry.Name
		if path != "" {
			if entry.Name == "" || entry.Name == "." || entry.Name == ".." || strings.ContainsAny(entry.Name, "/\\\x00") {
				continue
			}
			fullPath = joinRemotePath(path, entry.Name)
			if entry.Dir && path == p.home {
				place := entry
				place.Display = (browserRow{item: entry}).label()
				place.Name = fullPath
				p.homeFolders = append(p.homeFolders, place)
			}
		} else if fullPath == "" {
			continue
		}
		p.rows = append(p.rows, browserRow{path: fullPath, item: entry})
	}
	p.pathLabel.SetText(path)
	p.updatePlaces()
	p.list.Refresh()
	p.list.ScrollToTop()
}

func (p *fileBrowserPane) updatePlaces() {
	paths := make(map[string]string)
	var options []string
	selected := ""
	add := func(label, path string) {
		if prior, exists := paths[label]; exists {
			if prior == path {
				return
			}
			label = path
			if _, exists := paths[label]; exists {
				return
			}
		}
		paths[label] = path
		options = append(options, label)
		if path == p.path {
			selected = label
		}
	}
	for _, entry := range p.places {
		label := entry.Name
		if entry.Home {
			label = i18n.Tf("Home (%s)", entry.Name)
		}
		add(label, entry.Name)
	}
	for _, entry := range p.homeFolders {
		if !entry.Hidden || p.hidden.Checked {
			add(entry.Display, entry.Name)
		}
	}
	if selected == "" && p.path != "" {
		add(p.path, p.path)
	}
	p.locations.OnChanged = nil
	p.locations.SetOptions(options)
	if selected == "" {
		p.locations.ClearSelected()
	} else {
		p.locations.SetSelected(selected)
	}
	p.locations.OnChanged = func(selected string) {
		if path, ok := paths[selected]; ok && path != p.path {
			p.browse(path)
		}
	}
}

func (p *fileBrowserPane) selectRow(id int, modifiers fyne.KeyModifier) {
	if p.loading || id < 0 || id >= len(p.rows) {
		return
	}
	switch {
	case modifiers&fyne.KeyModifierShift != 0 && p.anchor >= 0:
		p.selection = make(map[int]bool)
		for i := min(p.anchor, id); i <= max(p.anchor, id); i++ {
			p.selection[i] = true
		}
	case modifiers&(fyne.KeyModifierControl|fyne.KeyModifierSuper) != 0 && p.selection != nil:
		p.selection[id] = !p.selection[id]
		p.anchor = id
	default:
		p.selection = map[int]bool{id: true}
		p.anchor = id
	}
	p.list.Refresh()
}

func (p *fileBrowserPane) selectedRows() []browserRow {
	var rows []browserRow
	if p.loading {
		return rows
	}
	for id, row := range p.rows {
		if p.selection[id] && !row.parent {
			rows = append(rows, row)
		}
	}
	return rows
}

func (p *fileBrowserPane) canMutate() bool {
	ft := p.window
	if ft.ctx.Err() != nil || p.path == "" || p.loading {
		return false
	}
	if ft.mutating || ft.current != nil || ft.activeID != "" {
		ft.setStatus("Wait for the current file operation to finish.")
		return false
	}
	return !p.remote || ft.manager != nil
}

func (p *fileBrowserPane) promptFolder() {
	if !p.canMutate() {
		return
	}
	path := p.path
	entry := widget.NewEntry()
	body := container.NewGridWrap(fyne.NewSize(320, 75), container.NewVBox(widget.NewLabel(i18n.T("Folder name:")), entry))
	dialog.ShowCustomConfirm(i18n.T("New folder"), i18n.T("&OK"), i18n.T("Cancel"), body, func(ok bool) {
		if !ok || path != p.path || !p.canMutate() {
			return
		}
		name := entry.Text
		if name == "" || name == "." || name == ".." || strings.ContainsAny(name, "/\\\x00") {
			p.window.setStatus("Invalid folder name or parent folder.")
			return
		}
		p.mutate(path, func(ctx context.Context) error {
			if p.remote {
				return p.window.manager.CreateDirectory(ctx, path, name)
			}
			return session.CreateLocalDirectory(path, name)
		})
	}, p.window.win)
	p.window.win.Canvas().Focus(entry)
}

func (p *fileBrowserPane) promptDelete() {
	if !p.canMutate() {
		return
	}
	path := p.path
	var names []string
	for _, row := range p.selectedRows() {
		names = append(names, row.item.Name)
	}
	if len(names) == 0 {
		return
	}
	if len(names) > 256 {
		p.window.setStatus("Select between 1 and 256 items to delete.")
		return
	}
	message := widget.NewLabel(i18n.Tf("Permanently delete %d selected item(s) from %s? Folders and their contents will be deleted. This cannot be undone.", len(names), path))
	message.Wrapping = fyne.TextWrapWord
	dialog.ShowCustomConfirm(i18n.T("Delete selected items"), i18n.T("&Yes"), i18n.T("&No"), container.NewGridWrap(fyne.NewSize(410, 95), message), func(ok bool) {
		if !ok || path != p.path || !p.canMutate() {
			return
		}
		p.mutate(path, func(ctx context.Context) error {
			if p.remote {
				return p.window.manager.DeleteEntries(ctx, path, names)
			}
			return session.DeleteLocalEntries(path, names)
		})
	}, p.window.win)
}

func (p *fileBrowserPane) mutate(path string, operation func(context.Context) error) {
	ft := p.window
	ft.mutating = true
	ft.setStatus("Updating the selected folder...")
	go func() {
		ctx, cancel := context.WithTimeout(ft.ctx, 30*time.Second)
		defer cancel()
		err := operation(ctx)
		fyne.Do(func() {
			if ft.ctx.Err() != nil {
				return
			}
			ft.mutating = false
			switch {
			case err == nil:
				ft.setStatus("Folder updated successfully.")
			case p.remote && errors.Is(err, context.DeadlineExceeded):
				ft.setStatus("Remote file operation timed out. Refresh to check the result.")
			default:
				ft.setStatusDetail("File operation failed: ", i18n.T(err.Error()))
			}
			if p.path == path && !p.loading {
				p.browse(path)
			}
		})
	}()
}

// A list row handles double-click and modifier selection while the Fyne list
// reuses the row widgets as the user scrolls.
type fileRowWidget struct {
	widget.BaseWidget
	pane      *fileBrowserPane
	id        int
	modifiers fyne.KeyModifier
	icon      *widget.Icon
	name      *widget.Label
	size      *widget.Label
	bg        *canvas.Rectangle
}

func newFileRowWidget(pane *fileBrowserPane) *fileRowWidget {
	r := &fileRowWidget{pane: pane, icon: widget.NewIcon(theme.FileIcon()), name: widget.NewLabel(""), size: widget.NewLabel(""), bg: canvas.NewRectangle(theme.Color(theme.ColorNameBackground))}
	r.name.Truncation = fyne.TextTruncateEllipsis
	r.size.Alignment = fyne.TextAlignTrailing
	r.ExtendBaseWidget(r)
	return r
}

func (r *fileRowWidget) update(id int, row browserRow, selected bool) {
	r.id = id
	icon := theme.FileIcon()
	if row.parent {
		icon = theme.MoveUpIcon()
	} else if row.item.Dir {
		icon = theme.FolderIcon()
	}
	r.icon.SetResource(icon)
	r.name.SetText(row.label())
	r.size.SetText("")
	if !row.item.Dir && row.item.Size >= 0 {
		r.size.SetText(formatFileSize(row.item.Size))
	}
	r.bg.FillColor = color.Transparent
	if selected {
		r.bg.FillColor = theme.Color(theme.ColorNameSelection)
	}
	r.bg.Refresh()
}

func (r *fileRowWidget) CreateRenderer() fyne.WidgetRenderer {
	left := container.NewGridWrap(fyne.NewSize(20, 24), r.icon)
	right := container.NewGridWrap(fyne.NewSize(110, 24), r.size)
	return widget.NewSimpleRenderer(container.NewStack(r.bg, container.NewBorder(nil, nil, left, right, r.name)))
}

func (r *fileRowWidget) MouseDown(ev *desktop.MouseEvent) { r.modifiers = ev.Modifier }
func (r *fileRowWidget) MouseUp(*desktop.MouseEvent)      {}
func (r *fileRowWidget) Tapped(*fyne.PointEvent)          { r.pane.selectRow(r.id, r.modifiers) }
func (r *fileRowWidget) DoubleTapped(*fyne.PointEvent) {
	p := r.pane
	if !p.loading && r.id >= 0 && r.id < len(p.rows) {
		if row := p.rows[r.id]; row.item.Dir {
			p.browse(row.path)
		} else {
			p.selectRow(r.id, r.modifiers)
		}
	}
}

func joinRemotePath(parent, child string) string {
	separator := "/"
	if len(parent) >= 2 && parent[1] == ':' {
		separator = "\\"
	}
	last := parent[len(parent)-1]
	if last == '/' || (separator == "\\" && last == '\\') {
		return parent + child
	}
	return parent + separator + child
}

func parentRemotePath(path string) string {
	rootLen := 1
	windows := len(path) >= 2 && path[1] == ':'
	if windows {
		rootLen = 3
	}
	for i := len(path) - 1; i >= rootLen-1; i-- {
		if path[i] == '/' || (windows && path[i] == '\\') {
			if i == rootLen-1 {
				if len(path) == rootLen {
					return ""
				}
				return path[:rootLen]
			}
			return path[:i]
		}
	}
	return ""
}
