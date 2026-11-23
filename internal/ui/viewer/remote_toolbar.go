package viewer

import (
	"cmp"
	"fmt"
	"image/color"
	"runtime"
	"slices"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/driver"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/theme"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/assets"
	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
)

const (
	toolbarCellWidth  = 150
	toolbarCellHeight = 42
	toolbarTabWidth   = 52
	toolbarTabHeight  = 18
	toolbarIconSize   = 24
)

type remoteToolbarLayout struct {
	expanded bool
}

func (l *remoteToolbarLayout) Layout(objects []fyne.CanvasObject, size fyne.Size) {
	background, tab := objects[0], objects[len(objects)-1]
	buttons := objects[1 : len(objects)-1]
	top := float32(0)
	if l.expanded {
		cell := float32(toolbarCellWidth)
		for _, button := range buttons {
			cell = max(cell, button.MinSize().Width)
		}
		cols := max(1, min(len(buttons), int((size.Width-4)/cell)))
		width := min(size.Width, float32(cols)*cell+4)
		left := (size.Width - width) / 2
		top = float32((len(buttons)+cols-1)/cols)*toolbarCellHeight + 2
		background.Move(fyne.NewPos(left, 0))
		background.Resize(fyne.NewSize(width, top))
		cell = (width - 4) / float32(cols)
		for i, button := range buttons {
			button.Move(fyne.NewPos(left+2+float32(i%cols)*cell, 1+float32(i/cols)*toolbarCellHeight))
			button.Resize(fyne.NewSize(cell, toolbarCellHeight))
		}
	}
	tab.Move(fyne.NewPos((size.Width-toolbarTabWidth)/2, top))
	tab.Resize(fyne.NewSize(toolbarTabWidth, toolbarTabHeight))
}

func (*remoteToolbarLayout) MinSize([]fyne.CanvasObject) fyne.Size {
	return fyne.NewSize(toolbarTabWidth, toolbarTabHeight)
}

// Match the Lazarus toolbar's 88% white surface over the remote desktop.
var (
	toolbarSurface     = color.NRGBA{R: 0xff, G: 0xff, B: 0xff, A: 224}
	toolbarInk         = color.NRGBA{R: 0x18, G: 0x40, B: 0x57, A: 0xff}
	toolbarDisabledInk = color.NRGBA{R: 0x77, G: 0x77, B: 0x77, A: 0xff}
	toolbarHighlight   = color.NRGBA{R: 0x18, G: 0x40, B: 0x57, A: 0x22}
)

type remoteToolbarTheme struct{ fyne.Theme }

func (t remoteToolbarTheme) Color(name fyne.ThemeColorName, variant fyne.ThemeVariant) color.Color {
	switch name {
	case theme.ColorNameForeground:
		return toolbarInk
	case theme.ColorNameButton, theme.ColorNameDisabledButton:
		return toolbarSurface
	case theme.ColorNameHover, theme.ColorNameFocus:
		return toolbarHighlight
	case theme.ColorNameDisabled:
		return toolbarDisabledInk
	}
	return t.Theme.Color(name, variant)
}

func (t remoteToolbarTheme) Size(name fyne.ThemeSizeName) float32 {
	switch name {
	case theme.SizeNameText:
		return 13
	case theme.SizeNameInlineIcon:
		return toolbarIconSize
	case theme.SizeNameButtonRadius, theme.SizeNameInnerPadding:
		return 0
	}
	return t.Theme.Size(name)
}

func (t remoteToolbarTheme) Font(style fyne.TextStyle) fyne.Resource {
	style.Bold = false
	return t.Theme.Font(style)
}

const toolbarMenuPadding = 8

type remoteToolbarMenuTheme struct{ remoteToolbarTheme }

func (t remoteToolbarMenuTheme) Color(name fyne.ThemeColorName, variant fyne.ThemeVariant) color.Color {
	if name == theme.ColorNameMenuBackground {
		return color.White
	}
	return t.remoteToolbarTheme.Color(name, variant)
}

func (t remoteToolbarMenuTheme) Size(name fyne.ThemeSizeName) float32 {
	if name == theme.SizeNameInnerPadding {
		return toolbarMenuPadding
	}
	return t.remoteToolbarTheme.Size(name)
}

// Fixed colors keep the menu glyphs legible when the app uses a dark theme.
var (
	toolbarMenuCheck = fyne.NewStaticResource("toolbar-menu-check.svg", []byte(
		`<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><path d="M1.4 11.5 6 16.1 16.6 5.5 18 6.9 6 18.9 0 12.9z" fill="#184057"/></svg>`))
	toolbarMenuUnchecked = fyne.NewStaticResource("toolbar-menu-unchecked.svg", []byte(
		`<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><path d="M0 0h24v24H0z" fill="none"/></svg>`))
	toolbarMenuArrow = fyne.NewStaticResource("toolbar-menu-arrow.svg", []byte(
		`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="m11 7 5 5-5 5z" fill="#184057"/></svg>`))
)

func (t remoteToolbarMenuTheme) Icon(name fyne.ThemeIconName) fyne.Resource {
	switch name {
	case theme.IconNameMenuExpand:
		// Fyne places the arrow's box against the edge. Its glyph ends
		// eight points before the edge, matching the menu's left inset.
		return toolbarMenuArrow
	default:
		return t.remoteToolbarTheme.Icon(name)
	}
}

// Paint the toolbar controls using explicit colors. Fyne may reapply the
// app theme to nested button labels after the viewer is attached to its canvas.
type remoteToolbarButton struct {
	widget.DisableableWidget
	text, hint              string
	icon                    fyne.Resource
	isTab, hovered, focused bool
	OnTapped                func()
	cursorIsReplicated      func() bool
	paintVersion            uint64
}

func newRemoteToolbarButton(icon fyne.Resource, action func()) *remoteToolbarButton {
	button := &remoteToolbarButton{icon: icon, OnTapped: action}
	button.ExtendBaseWidget(button)
	return button
}

func (b *remoteToolbarButton) SetText(text string) { b.text = text; b.Refresh() }
func (b *remoteToolbarButton) AccessibilityLabel() string {
	if b.isTab {
		return b.hint
	}
	return b.text
}
func (*remoteToolbarButton) AccessibilityRole() fyne.AccessibleRole { return fyne.AccessibleRoleButton }
func (b *remoteToolbarButton) Cursor() desktop.Cursor {
	if b.Disabled() || (b.cursorIsReplicated != nil && b.cursorIsReplicated()) {
		return desktop.DefaultCursor
	}
	return desktop.PointerCursor
}
func (b *remoteToolbarButton) MouseIn(*desktop.MouseEvent)  { b.hovered = true; b.Refresh() }
func (*remoteToolbarButton) MouseMoved(*desktop.MouseEvent) {}
func (b *remoteToolbarButton) MouseOut()                    { b.hovered = false; b.Refresh() }
func (b *remoteToolbarButton) FocusGained()                 { b.focused = true; b.Refresh() }
func (b *remoteToolbarButton) FocusLost()                   { b.focused = false; b.Refresh() }
func (*remoteToolbarButton) TypedRune(rune)                 {}
func (b *remoteToolbarButton) TypedKey(event *fyne.KeyEvent) {
	switch event.Name {
	case fyne.KeySpace, fyne.KeyEnter, fyne.KeyReturn:
		b.Tapped(nil)
	}
}
func (b *remoteToolbarButton) Tapped(*fyne.PointEvent) {
	if !b.Disabled() && b.OnTapped != nil {
		b.OnTapped()
	}
}

func (b *remoteToolbarButton) CreateRenderer() fyne.WidgetRenderer {
	text := canvas.NewText(b.text, toolbarInk)
	text.TextSize = 13
	highlight := canvas.NewRectangle(color.Transparent)
	objects := []fyne.CanvasObject{highlight}
	if b.isTab {
		text.Alignment = fyne.TextAlignCenter
		objects = []fyne.CanvasObject{canvas.NewRectangle(toolbarSurface), highlight}
	}
	var icon *canvas.Image
	if b.icon != nil {
		icon = canvas.NewImageFromResource(b.icon)
		icon.FillMode = canvas.ImageFillContain
		objects = append(objects, icon)
	}
	r := &remoteToolbarButtonRenderer{button: b, text: text, highlight: highlight, icon: icon, objects: append(objects, text)}
	r.Refresh()
	return r
}

type remoteToolbarButtonRenderer struct {
	button    *remoteToolbarButton
	text      *canvas.Text
	highlight *canvas.Rectangle
	icon      *canvas.Image
	objects   []fyne.CanvasObject
}

func (r *remoteToolbarButtonRenderer) Objects() []fyne.CanvasObject { return r.objects }
func (*remoteToolbarButtonRenderer) Destroy()                       {}
func (r *remoteToolbarButtonRenderer) MinSize() fyne.Size {
	if r.button.isTab {
		return fyne.NewSize(toolbarTabWidth, toolbarTabHeight)
	}
	return fyne.NewSize(r.text.MinSize().Width+36, toolbarCellHeight)
}
func (r *remoteToolbarButtonRenderer) Layout(size fyne.Size) {
	r.highlight.Resize(size)
	if r.button.isTab {
		r.objects[0].Resize(size)
		r.text.Resize(size)
		return
	}
	contentWidth := r.text.MinSize().Width + 28
	x := max(float32(4), (size.Width-contentWidth)/2)
	r.icon.Move(fyne.NewPos(x, (size.Height-24)/2))
	r.icon.Resize(fyne.NewSquareSize(24))
	r.text.Move(fyne.NewPos(x+28, 0))
	r.text.Resize(fyne.NewSize(max(0, size.Width-x-28), size.Height))
}
func (r *remoteToolbarButtonRenderer) Refresh() {
	r.button.paintVersion++
	r.text.Text = r.button.text
	r.text.Color = toolbarInk
	r.highlight.FillColor = color.Transparent
	if r.button.Disabled() {
		r.text.Color = toolbarDisabledInk
	} else if r.button.hovered || r.button.focused {
		r.highlight.FillColor = toolbarHighlight
	}
	if r.icon != nil {
		resource := r.button.icon
		if r.button.Disabled() {
			resource = theme.NewDisabledResource(resource)
		}
		if resource.Name() != r.icon.Resource.Name() {
			r.icon.Resource = resource
			r.icon.Refresh()
		}
	}
	r.Layout(r.button.Size())
	r.highlight.Refresh()
	r.text.Refresh()
}

func (r *RemoteSessionWindow) buildToolbar() fyne.CanvasObject {
	full := newRemoteToolbarButton(assets.ToolbarFullscreenResource, r.toggleFullscreen)
	files := newRemoteToolbarButton(assets.ToolbarFilesResource, r.actions.OnOpenFiles)
	actions := newRemoteToolbarButton(assets.ToolbarControlResource, nil)
	actions.OnTapped = func() { r.showToolbarMenu(actions, r.actionsMenu()) }
	display := newRemoteToolbarButton(assets.ToolbarDisplayResource, nil)
	display.OnTapped = func() {
		if r.resolution.CatalogID == 0 {
			r.requestResolution(0)
		}
		r.showToolbarMenu(display, r.displayMenu())
	}
	closeButton := newRemoteToolbarButton(assets.ToolbarDisconnectResource, r.Close)
	r.toolbarButtons = []*remoteToolbarButton{full, files, actions, display, closeButton}
	r.toolbarLayout = &remoteToolbarLayout{}
	background := canvas.NewRectangle(toolbarSurface)
	objects := []fyne.CanvasObject{background}
	for _, button := range r.toolbarButtons {
		objects = append(objects, button)
	}
	files.Disable()
	tab := newRemoteToolbarButton(nil, nil)
	tab.isTab = true
	tab.cursorIsReplicated = r.cursorIsReplicated
	tab.OnTapped = func() {
		r.setToolbarExpanded(!r.toolbarLayout.expanded)
		if r.win != nil {
			r.win.Canvas().Focus(r.video)
		}
	}
	objects = append(objects, tab)
	r.toolbar = container.New(r.toolbarLayout, objects...)
	r.setToolbarExpanded(false)
	r.refreshLabels()
	return r.toolbar
}

func (r *RemoteSessionWindow) setToolbarExpanded(expanded bool) {
	r.toolbarLayout.expanded = expanded
	for _, object := range r.toolbar.Objects[:len(r.toolbar.Objects)-1] {
		if expanded {
			object.Show()
		} else {
			object.Hide()
		}
	}
	r.refreshToolbarTab()
	r.toolbar.Refresh()
	if r.monitor != nil {
		r.monitor.reposition()
	}
}

func (r *RemoteSessionWindow) refreshToolbarTab() {
	tab := r.toolbar.Objects[len(r.toolbar.Objects)-1].(*remoteToolbarButton)
	if r.toolbarLayout.expanded {
		tab.hint = i18n.T("Hide toolbar")
		tab.SetText("▴")
	} else {
		tab.hint = i18n.T("Show toolbar")
		tab.SetText("▾")
	}
}

func (r *RemoteSessionWindow) refreshLabels() {
	fullscreen := i18n.T("Full screen")
	if r.fullscreen {
		fullscreen = i18n.T("Exit full screen")
	}
	for i, caption := range []string{fullscreen, i18n.T("File transfer"), i18n.T("Control actions ▾"),
		i18n.T("Display settings ▾"), i18n.T("Disconnect")} {
		r.toolbarButtons[i].SetText(caption)
	}
	r.refreshToolbarTab()
	r.toolbar.Refresh()
	if r.monitor != nil {
		r.monitor.updateText()
		r.monitor.reposition()
	}
}

func isX11Window(win fyne.Window) bool {
	native, ok := win.(driver.NativeWindow)
	if !ok {
		return false
	}
	var x11 bool
	native.RunNative(func(ctx any) {
		_, x11 = ctx.(driver.X11WindowContext)
	})
	return x11
}

func (r *RemoteSessionWindow) stopFullscreenTimers() {
	for _, t := range r.fullscreenTimers {
		t.Stop()
	}
	r.fullscreenTimers = nil
}

func (r *RemoteSessionWindow) toggleFullscreen() {
	if r.win == nil {
		return
	}
	r.stopFullscreenTimers()
	entering := !r.win.FullScreen()
	if entering {
		if size := r.win.Canvas().Size(); !size.IsZero() {
			r.windowedSize = size
		}
		if runtime.GOOS == "linux" && isX11Window(r.win) {
			r.windowedPosX, r.windowedPosY, r.hasWindowedPos = getX11WindowPos(r.win)
		} else {
			r.hasWindowedPos = false
		}
	}
	r.fullscreen = entering
	r.win.SetFullScreen(r.fullscreen)
	if !entering && runtime.GOOS == "linux" && !r.windowedSize.IsZero() {
		target := r.windowedSize
		posX, posY, hasPos := r.windowedPosX, r.windowedPosY, r.hasWindowedPos
		if isX11Window(r.win) {
			// On GNOME/Mutter XWayland, exiting fullscreen sends an initial
			// ConfigureNotify followed ~100ms later by a second ConfigureNotify
			// that subtracts the titlebar height from the client area and shifts
			// the window down by the same amount. Restore both size and position
			// once the window manager finishes re-decorating.
			for _, delay := range []time.Duration{150 * time.Millisecond, 350 * time.Millisecond} {
				r.fullscreenTimers = append(r.fullscreenTimers, time.AfterFunc(delay, func() {
					fyne.Do(func() {
						if r.closed || r.win == nil || r.win.FullScreen() {
							return
						}
						cur := r.win.Canvas().Size()
						if cur.Width == target.Width && cur.Height < target.Height {
							r.win.Resize(target)
						}
						if hasPos {
							if cx, cy, ok := getX11WindowPos(r.win); ok && (cx != posX || cy != posY) {
								setX11WindowPos(r.win, posX, posY)
							}
						}
					})
				}))
			}
		} else {
			// On Wayland, GLFW's SetMonitor(nil, ...) updates wl.width/height without
			// firing SizeCallback, so the compositor's matching configure event becomes
			// a no-op and Fyne's canvas stays stuck at fullscreen size. Explicitly
			// resizing back forces Fyne's canvas and native video surface to match.
			r.win.Resize(target)
		}
	}
	r.refreshLabels()
	r.win.Canvas().Focus(r.video)
}

func (r *RemoteSessionWindow) showToolbarMenu(anchor *remoteToolbarButton, menu *fyne.Menu) {
	driver := fyne.CurrentApp().Driver()
	pos := driver.AbsolutePositionForObject(anchor).AddXY(0, anchor.Size().Height)
	canvas := r.win.Canvas()
	popup := widget.NewPopUpMenu(toolbarMenuWithCheckIcons(menu, false), canvas)
	popup.OnDismiss = func() {
		r.toolbarPopup, r.toolbarPopupOverlay = nil, nil
		r.toolbarOverlayCache = toolbarOverlayCache{}
		popup.Hide()
		canvas.Focus(r.video)
	}
	// Menus are canvas overlays, outside the toolbar's theme scope.
	styleToolbarPopup(popup, menu)
	popup.Resize(popup.MinSize())
	popup.ShowAtPosition(pos)
	r.toolbarPopup, r.toolbarPopupOverlay = popup, canvas.Overlays().Top()
}

func toolbarMenuHasChecks(menu *fyne.Menu) bool {
	return slices.ContainsFunc(menu.Items, func(item *fyne.MenuItem) bool { return item.Checked })
}

// Supply the check as a row icon at construction. Fyne's menu refresh swaps
// the themed check resource without reloading the already rendered image.
func toolbarMenuWithCheckIcons(menu *fyne.Menu, submenu bool) *fyne.Menu {
	checked := toolbarMenuHasChecks(menu)
	items := make([]*fyne.MenuItem, len(menu.Items))
	for i, item := range menu.Items {
		row := *item
		if row.ChildMenu != nil {
			row.ChildMenu = toolbarMenuWithCheckIcons(row.ChildMenu, true)
		}
		if checked && !row.IsSeparator {
			row.Icon = toolbarMenuUnchecked
			if row.Checked {
				row.Icon = toolbarMenuCheck
			}
			row.Checked = false
		}
		items[i] = &row
	}
	if submenu && checked {
		// Reserve a slot for the width spacer before Fyne creates the menu renderer.
		items = append(items, fyne.NewMenuItemSeparator())
	}
	return fyne.NewMenu(menu.Label, items...)
}

func styleToolbarPopup(popup *widget.PopUpMenu, source *fyne.Menu) {
	toolbarTheme := remoteToolbarTheme{fyne.CurrentApp().Settings().Theme()}
	container.NewThemeOverride(popup, remoteToolbarMenuTheme{toolbarTheme})
	refreshToolbarSubmenus(popup.Menu, source)
}

func refreshToolbarSubmenus(menu *widget.Menu, source *fyne.Menu) {
	for i, item := range source.Items {
		branch, ok := menu.Items[i].(interface{ Child() *widget.Menu })
		if !ok || item.ChildMenu == nil {
			continue
		}
		child := branch.Child()
		child.Refresh()
		if toolbarMenuHasChecks(item.ChildMenu) {
			// Fyne sizes the submenu to its widest row. Add the icon width
			// and its gap to match the text inset on the left.
			spacer := canvas.NewRectangle(color.Transparent)
			spacer.SetMinSize(fyne.NewSize(child.MinSize().Width+toolbarIconSize+toolbarMenuPadding, 0))
			child.Items[len(item.ChildMenu.Items)] = spacer
			child.Refresh()
		}
		refreshToolbarSubmenus(child, item.ChildMenu)
	}
}

func (r *RemoteSessionWindow) actionsMenu() *fyne.Menu {
	wallpaper := fyne.NewMenuItem(i18n.T("Hide desktop wallpaper"), func() {
		r.actions.OnToggleWallpaper(!r.wallpaperHidden)
	})
	wallpaper.Checked = r.wallpaperHidden
	wallpaper.Disabled = !r.video.ControlActive() || r.capabilities&protocol.CapDesktopWallpaper == 0 ||
		r.actions.OnToggleWallpaper == nil
	monitor := fyne.NewMenuItem(i18n.T("Session monitor"), func() {
		enabled := !r.monitor.enabled
		if r.actions.OnToggleMonitor != nil {
			if err := r.actions.OnToggleMonitor(enabled); err != nil {
				dialog.ShowInformation(i18n.T("Session monitor"), i18n.Tf("Unable to save the session monitor setting: %s", err.Error()), r.win)
				return
			}
		}
		r.monitor.setEnabled(enabled)
	})
	monitor.Checked = r.monitor.enabled

	codec := fyne.NewMenuItem(i18n.T("Codec"), nil)
	codec.Disabled = len(r.codecProfiles) == 0 || r.actions.OnSelectCodecProfile == nil
	profiles := []protocol.VideoCodecProfile{protocol.CodecProfileHEVCHardware, protocol.CodecProfileH264Hardware,
		protocol.CodecProfileH264Software, protocol.CodecProfileHEVCSoftware}
	items := make([]*fyne.MenuItem, 0, len(profiles))
	for _, profile := range profiles {
		if !slices.Contains(r.codecProfiles, profile) {
			continue
		}
		item := fyne.NewMenuItem(i18n.T(protocol.CodecProfileName(profile)), func() {
			r.actions.OnSelectCodecProfile(profile)
		})
		item.Checked = r.codecProfile == profile
		item.Disabled = codec.Disabled
		items = append(items, item)
	}
	codec.ChildMenu = fyne.NewMenu("", items...)
	return fyne.NewMenu("", wallpaper, monitor, codec)
}

func (r *RemoteSessionWindow) displayMenu() *fyne.Menu {
	resolution := fyne.NewMenuItem(i18n.T("Screen resolution"), nil)
	modes := r.resolutionItems()
	resolution.Disabled = !r.video.ControlActive() || len(modes) == 0 ||
		time.Now().Before(r.resolutionPendingUntil)
	if len(modes) != 0 {
		resolution.ChildMenu = fyne.NewMenu("", modes...)
	}

	quality := fyne.NewMenuItem(i18n.T("Video quality"), nil)
	quality.Disabled = r.capabilities&protocol.CapVideoQuality == 0 || r.actions.OnSelectQuality == nil
	items := make([]*fyne.MenuItem, 0, 3)
	for _, choice := range []struct {
		label  string
		preset media.QualityPreset
	}{{"Quality", media.QualityHigh}, {"Balanced", media.QualityBalanced}, {"Data saver", media.QualityDataSaver}} {
		item := fyne.NewMenuItem(i18n.T(choice.label), func() { r.actions.OnSelectQuality(choice.preset) })
		item.Checked = choice.preset == r.quality
		items = append(items, item)
	}
	quality.ChildMenu = fyne.NewMenu("", items...)
	actualSize := fyne.NewMenuItem(i18n.T("Actual size (100%)"), func() {
		r.setActualSize(!r.video.ActualSize())
	})
	actualSize.Checked = r.video.ActualSize()
	return fyne.NewMenu("", resolution, quality, actualSize)
}

func (r *RemoteSessionWindow) SetToolbarCapabilities(caps protocol.Capabilities, profiles []protocol.VideoCodecProfile, active protocol.VideoCodecProfile) {
	profilesCopy := append([]protocol.VideoCodecProfile(nil), profiles...)
	fyne.Do(func() {
		if r.closed {
			return
		}
		r.capabilities, r.codecProfiles, r.codecProfile = caps, profilesCopy, active
		if len(r.toolbarButtons) > 1 {
			if caps&protocol.CapFileTransferShared != 0 && r.actions.OnOpenFiles != nil {
				r.toolbarButtons[1].Enable()
			} else {
				r.toolbarButtons[1].Disable()
			}
		}
	})
}

func (r *RemoteSessionWindow) SetCodecProfile(profile protocol.VideoCodecProfile) {
	fyne.Do(func() { r.codecProfile = profile })
}

func (r *RemoteSessionWindow) SetVideoQuality(preset media.QualityPreset) {
	fyne.Do(func() { r.quality = preset })
}

func (r *RemoteSessionWindow) SetWallpaperHidden(hidden bool) {
	fyne.Do(func() { r.wallpaperHidden = hidden })
}

func (r *RemoteSessionWindow) requestResolution(index uint32) {
	if !r.video.ControlActive() || r.capabilities&protocol.CapScreenResolution == 0 ||
		r.actions.OnScreenResolution == nil || time.Now().Before(r.resolutionPendingUntil) {
		return
	}
	r.resolutionSequence++
	request := protocol.ResolutionMessage{Kind: protocol.ResMsgList, Sequence: r.resolutionSequence}
	if index != 0 {
		request.Kind, request.Selected, request.CatalogID = protocol.ResMsgSet, index, r.resolution.CatalogID
		r.video.ResetSentPointer()
	}
	if wire, err := protocol.EncodeResolutionMessage(request); err == nil && r.actions.OnScreenResolution(wire) {
		r.resolutionPendingUntil = time.Now().Add(5 * time.Second)
	}
}

func (r *RemoteSessionWindow) HandleScreenResolution(msg protocol.ResolutionMessage) {
	fyne.Do(func() {
		if r.closed {
			return
		}
		if msg.Kind == protocol.ResMsgLayout {
			inset := float32(msg.TopInset) / float32(max(1, msg.Height))
			r.monitor.remoteTopInset = min(float32(0.9), max(float32(0), inset))
			r.monitor.reposition()
			return
		}
		if msg.Sequence != r.resolutionSequence {
			return
		}
		switch msg.Kind {
		case protocol.ResMsgCatalog:
			r.resolution = msg
			r.resolutionRetries = 0
			if r.defaultResolution.Width == 0 && msg.Selected != 0 && int(msg.Selected) <= len(msg.Modes) {
				r.defaultResolution = msg.Modes[msg.Selected-1]
			}
		case protocol.ResMsgError:
			r.resolutionPendingUntil = time.Time{}
			if len(r.resolution.Modes) == 0 && r.resolutionRetries < 3 {
				r.resolutionRetries++
				time.AfterFunc(1500*time.Millisecond, func() {
					fyne.Do(func() {
						if !r.closed && len(r.resolution.Modes) == 0 {
							r.requestResolution(0)
						}
					})
				})
			}
			return
		default:
			return
		}
		r.resolutionPendingUntil = time.Time{}
	})
}

func (r *RemoteSessionWindow) resolutionItems() []*fyne.MenuItem {
	modes := r.resolution.Modes
	if len(modes) == 0 {
		return nil
	}
	defaultMode := r.defaultResolution
	size := func(m protocol.ResolutionMode) [2]uint32 { return [2]uint32{m.Width, m.Height} }
	retina := func(m protocol.ResolutionMode) bool { return m.PhysicalWidth > m.Width && m.PhysicalHeight > m.Height }
	menuItem := func(mode protocol.ResolutionMode, index uint32, isDefault bool) *fyne.MenuItem {
		label := fmt.Sprintf("%d x %d", mode.Width, mode.Height)
		if isDefault {
			label += " (" + i18n.T("default") + ")"
		}
		item := fyne.NewMenuItem(label, func() { r.requestResolution(index) })
		item.Checked = r.resolution.Selected != 0 && int(r.resolution.Selected) <= len(modes) && size(modes[r.resolution.Selected-1]) == size(mode)
		item.Disabled = index == 0
		return item
	}
	preferred := make(map[[2]uint32]uint32)
	var defaultIndex uint32
	for i, mode := range modes {
		index := uint32(i + 1)
		if mode == defaultMode {
			defaultIndex = index
		}
		if size(mode) == size(defaultMode) || retina(defaultMode) && !retina(mode) {
			continue
		}
		previous := preferred[size(mode)]
		if previous == 0 || mode.PhysicalWidth > modes[previous-1].PhysicalWidth ||
			mode.PhysicalWidth == modes[previous-1].PhysicalWidth && mode.PhysicalHeight > modes[previous-1].PhysicalHeight {
			preferred[size(mode)] = index
		}
	}
	ordered := make([]uint32, 0, len(preferred))
	for _, index := range preferred {
		ordered = append(ordered, index)
	}
	slices.SortFunc(ordered, func(i, j uint32) int {
		a, b := modes[i-1], modes[j-1]
		if area := cmp.Compare(uint64(b.Width)*uint64(b.Height), uint64(a.Width)*uint64(a.Height)); area != 0 {
			return area
		}
		return cmp.Compare(b.Width, a.Width)
	})
	items := make([]*fyne.MenuItem, 0, len(ordered)+2)
	if defaultMode.Width != 0 {
		items = append(items, menuItem(defaultMode, defaultIndex, true), fyne.NewMenuItemSeparator())
	}
	for _, index := range ordered {
		items = append(items, menuItem(modes[index-1], index, false))
	}
	return items
}
