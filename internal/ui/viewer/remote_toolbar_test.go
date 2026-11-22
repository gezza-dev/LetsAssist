package viewer

import (
	"image/color"
	"slices"
	"testing"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/test"
	"fyne.io/fyne/v2/theme"
	"fyne.io/fyne/v2/widget"

	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/ui/i18n"
)

func TestRemoteToolbarLayoutAndMenus(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	var resolutionRequests []protocol.ResolutionMessage
	var qualityChoice media.QualityPreset
	var codecChoice protocol.VideoCodecProfile
	r := NewRemoteSessionWindow(app, "Remote", false, RemoteSessionActions{
		OnSelectQuality:      func(quality media.QualityPreset) { qualityChoice = quality },
		OnSelectCodecProfile: func(codec protocol.VideoCodecProfile) { codecChoice = codec },
		OnOpenFiles:          func() {},
		OnScreenResolution: func(wire string) bool {
			msg, err := protocol.DecodeResolutionMessage(wire)
			if err != nil {
				t.Fatal(err)
			}
			resolutionRequests = append(resolutionRequests, msg)
			return true
		},
	})
	defer r.Close()

	tab := r.toolbar.Objects[len(r.toolbar.Objects)-1].(*remoteToolbarButton)
	r.toolbar.Resize(fyne.NewSize(1000, 600))
	if r.toolbarLayout.expanded || tab.Position() != fyne.NewPos(474, 0) ||
		tab.Size() != fyne.NewSize(52, 18) || tab.AccessibilityLabel() != i18n.T("Show toolbar") {
		t.Fatal("toolbar must start collapsed with a centered tab")
	}
	tab.OnTapped()
	if tab.Position() != fyne.NewPos(474, 44) || tab.AccessibilityLabel() != i18n.T("Hide toolbar") {
		t.Fatal("expanded tab must sit below the centered toolbar")
	}
	if !r.toolbarButtons[1].Disabled() {
		t.Fatal("file transfer enabled without peer support")
	}
	r.toolbar.Resize(fyne.NewSize(430, 600))
	if tab.Position() != fyne.NewPos(189, 128) || r.toolbarButtons[2].Position().Y != 43 {
		t.Fatal("narrow toolbar must wrap into equal cells")
	}
	tab.OnTapped()
	if tab.Position().Y != 0 {
		t.Fatal("collapsed tab should return to the top edge")
	}

	r.SetToolbarCapabilities(protocol.CapFileTransferShared|protocol.CapScreenResolution|protocol.CapVideoQuality,
		[]protocol.VideoCodecProfile{protocol.CodecProfileH264Hardware, protocol.CodecProfileHEVCHardware}, protocol.CodecProfileH264Hardware)
	if r.toolbarButtons[1].Disabled() {
		t.Fatal("negotiated file transfer should be enabled")
	}
	actions := r.actionsMenu()
	labels := func(menu *fyne.Menu) []string {
		var labels []string
		for _, item := range menu.Items {
			labels = append(labels, item.Label)
		}
		return labels
	}
	if got := labels(actions); !slices.Equal(got, []string{i18n.T("Hide desktop wallpaper"), i18n.T("Session monitor"), i18n.T("Codec")}) {
		t.Fatalf("control actions menu = %v", got)
	}
	codecs := actions.Items[2].ChildMenu
	if got := labels(codecs); !slices.Equal(got, []string{i18n.T("H.265 hardware"), i18n.T("H.264 hardware")}) {
		t.Fatalf("codec submenu = %v", got)
	}
	if !codecs.Items[1].Checked {
		t.Fatal("codec submenu must mark the active profile")
	}
	codecs.Items[1].Action()
	if codecChoice != protocol.CodecProfileH264Hardware {
		t.Fatal("codec action was not routed to the session")
	}
	display := r.displayMenu()
	if got := labels(display); !slices.Equal(got, []string{i18n.T("Screen resolution"), i18n.T("Video quality"), i18n.T("Actual size (100%)")}) {
		t.Fatalf("display menu = %v", got)
	}
	if display.Items[2].Checked {
		t.Fatal("actual size must default to unchecked")
	}
	display.Items[2].Action()
	if !r.video.ActualSize() || !r.displayMenu().Items[2].Checked {
		t.Fatal("actual size menu item did not toggle 100% mode")
	}
	r.displayMenu().Items[2].Action()
	if r.video.ActualSize() {
		t.Fatal("actual size menu item did not return to fit mode")
	}
	quality := display.Items[1].ChildMenu
	if got := labels(quality); !slices.Equal(got, []string{i18n.T("Quality"), i18n.T("Balanced"), i18n.T("Data saver")}) {
		t.Fatalf("quality submenu = %v", got)
	}
	quality.Items[2].Action()
	if qualityChoice != media.QualityDataSaver {
		t.Fatal("quality action was not routed to the session")
	}

	r.video.SetControlActive(true)
	r.requestResolution(0)
	r.HandleScreenResolution(protocol.ResolutionMessage{
		Kind: protocol.ResMsgCatalog, Sequence: resolutionRequests[0].Sequence, CatalogID: 9, Selected: 2,
		Modes: []protocol.ResolutionMode{{Width: 1280, Height: 720}, {Width: 1920, Height: 1080}},
	})
	modes := r.displayMenu().Items[0].ChildMenu
	if modes == nil || len(modes.Items) != 3 || !modes.Items[0].Checked || !modes.Items[1].IsSeparator {
		t.Fatal("resolution submenu must show the original default first")
	}
	modes.Items[2].Action()
	if got := resolutionRequests[1]; got.Kind != protocol.ResMsgSet || got.CatalogID != 9 || got.Selected != 1 {
		t.Fatalf("resolution request = %+v", got)
	}
}

func TestToolbarMenuAppearance(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	win := app.NewWindow("Toolbar")
	defer win.Close()
	branch := fyne.NewMenuItem("Video quality", nil)
	choice := fyne.NewMenuItem("Quality", func() {})
	choice.Checked = true
	selected := false
	longChoice := fyne.NewMenuItem("Balanced bandwidth", func() { selected = true })
	branch.ChildMenu = fyne.NewMenu("", choice, longChoice)
	source := fyne.NewMenu("", branch)
	popup := widget.NewPopUpMenu(toolbarMenuWithCheckIcons(source, false), win.Canvas())
	styleToolbarPopup(popup, source)
	popup.Resize(popup.MinSize())
	popup.Show()
	defer popup.Hide()
	popup.ActivateNext()
	popup.ActivateLastSubmenu()
	child := popup.Items[0].(interface{ Child() *widget.Menu }).Child()
	for _, menu := range []*widget.Menu{popup.Menu, child} {
		if padding := menu.Theme().Size(theme.SizeNameInnerPadding); padding != toolbarMenuPadding {
			t.Errorf("menu padding = %v, want %d", padding, toolbarMenuPadding)
		}
		row := menu.Items[0].(fyne.Widget)
		var label *canvas.Text
		var icon *canvas.Image
		for _, part := range test.WidgetRenderer(row).Objects() {
			switch part := part.(type) {
			case *canvas.Text:
				label = part
			case *canvas.Image:
				if part.Visible() {
					icon = part
				}
			}
		}
		if label == nil || icon == nil {
			t.Fatal("menu row lacks its label or indicator")
		}
		if menu == child {
			if icon.Resource != toolbarMenuCheck || icon.Position().X != toolbarMenuPadding {
				t.Errorf("submenu check: resource=%s, x=%v", icon.Resource.Name(), icon.Position().X)
			}
		} else {
			if icon.Resource != toolbarMenuArrow || label.Position().X != toolbarMenuPadding {
				t.Errorf("menu arrow: resource=%s, label x=%v", icon.Resource.Name(), label.Position().X)
			}
		}
		fill := test.WidgetRenderer(menu).Objects()[0].(*canvas.Rectangle).FillColor
		if fill != color.White {
			t.Errorf("menu surface = %v, want opaque white", fill)
		}
	}
	longRow := child.Items[1].(fyne.Widget)
	for _, part := range test.WidgetRenderer(longRow).Objects() {
		if label, ok := part.(*canvas.Text); ok {
			left := label.Position().X
			right := longRow.Size().Width - left - label.MinSize().Width
			if left != 2*toolbarMenuPadding+toolbarIconSize || right != left {
				t.Errorf("submenu label margins = %v left, %v right", left, right)
			}
		}
	}
	popup.ActivateNext()
	popup.ActivateNext()
	popup.TriggerLast()
	if !selected {
		t.Error("keyboard navigation skipped the last submenu choice")
	}
}

func TestViewerToolbarPopupsKeepNativeVideo(t *testing.T) {
	app := test.NewApp()
	defer app.Quit()
	r := NewRemoteSessionWindow(app, "Remote", false, RemoteSessionActions{
		OnSelectCodecProfile: func(protocol.VideoCodecProfile) {},
		OnSelectQuality:      func(media.QualityPreset) {},
	})
	defer r.Close()
	r.onVideoFrame(1920, 1200)
	r.setToolbarExpanded(true)
	r.SetToolbarCapabilities(protocol.CapVideoQuality, []protocol.VideoCodecProfile{
		protocol.CodecProfileHEVCHardware,
	}, protocol.CodecProfileHEVCHardware)

	for _, index := range []int{2, 3} {
		_, before := r.nativeVideoArea()
		r.toolbarButtons[index].OnTapped()
		popup := r.toolbarPopup
		_, area := r.nativeVideoArea()
		root := r.nativeToolbarOverlay()
		scale := r.win.Canvas().Scale()
		if before != area || root == nil || root.Size != scaledSize(popup.Size(), scale) {
			t.Fatalf("toolbar button %d changed native video geometry: before %+v, after %+v, menu %+v", index, before, area, root)
		}
		assertToolbarOverlayPainted(t, root)
		var child *widget.Menu
		for step := 0; step < len(popup.Items); step++ {
			popup.ActivatePrevious()
			if popup.ActivateLastSubmenu() {
				for i := len(popup.Items) - 1; i >= 0; i-- {
					if branch, ok := popup.Items[i].(interface{ Child() *widget.Menu }); ok {
						if c := branch.Child(); c != nil && c.Visible() {
							child = c
							break
						}
					}
				}
				break
			}
		}
		if child == nil {
			t.Fatalf("toolbar button %d could not activate its last submenu", index)
		}
		_, area = r.nativeVideoArea()
		menu := r.nativeToolbarOverlay()
		if before != area || menu == nil || menu.Size.Width <= root.Size.Width ||
			!child.Visible() {
			t.Fatalf("toolbar button %d changed native video geometry or omitted the submenu: area %+v, menu %+v", index, area, menu)
		}
		assertToolbarOverlayPainted(t, menu)
		popup.DeactivateLastSubmenu()
		if frame := r.nativeToolbarOverlay(); frame == nil || frame.NativeVideoRect != root.NativeVideoRect {
			t.Fatalf("toolbar button %d left a surface for a hidden submenu: %+v", index, frame)
		}
		modal := widget.NewModalPopUp(widget.NewLabel("Dialog"), r.win.Canvas())
		modal.Show()
		_, area = r.nativeVideoArea()
		if !area.UseSoftware || r.nativeToolbarOverlay() != nil {
			t.Fatal("modal dialog must retain software compositing")
		}
		modal.Hide()
		popup.Dismiss()
		_, area = r.nativeVideoArea()
		if before != area || r.nativeToolbarOverlay() != nil {
			t.Fatalf("toolbar button %d left an overlay after dismissal: %+v", index, area)
		}
	}
}

func TestNativeToolbarBarContainsPaintedStripAndTab(t *testing.T) {
	app := test.NewTempApp(t)
	r := NewRemoteSessionWindow(app, "Remote", false, RemoteSessionActions{})
	defer r.Close()
	r.onVideoFrame(1920, 1080)
	r.win.Resize(fyne.NewSize(960, 540))

	collapsed := r.nativeToolbarBar()
	if collapsed == nil || collapsed.Size != fyne.NewSize(toolbarTabWidth, toolbarTabHeight) {
		t.Fatalf("missing collapsed tab: %+v", collapsed)
	}
	tab := r.toolbar.Objects[len(r.toolbar.Objects)-1].(*remoteToolbarButton)
	tab.Tapped(nil)
	expanded := r.nativeToolbarBar()
	if expanded == nil || expanded.Size.Width <= collapsed.Size.Width || expanded.Size.Height <= collapsed.Size.Height {
		t.Fatalf("missing expanded toolbar and tab: %+v", expanded)
	}
	pixels := expanded.Pixels
	strip := pixels.NRGBAAt(4, 4)
	tabPixel := pixels.NRGBAAt(pixels.Bounds().Dx()/2-20, pixels.Bounds().Dy()-4)
	if strip.R < 220 || strip.A < 200 || tabPixel.R < 220 || tabPixel.A < 200 {
		t.Fatalf("expanded toolbar frame was not fully painted: strip %v, tab %v", strip, tabPixel)
	}
	if got := r.nativeToolbarBar(); got != expanded {
		t.Fatal("an unchanged toolbar should reuse its painted frame")
	}
	tab.MouseIn(nil)
	if got := r.nativeToolbarBar(); got == expanded || got == nil {
		t.Fatal("the tab's hover state should update the painted frame")
	}
}

func assertToolbarOverlayPainted(t *testing.T, overlay *NativeToolbarOverlay) {
	t.Helper()
	var light, ink int
	pixels := overlay.Pixels.Pix
	for i := 0; i+3 < len(pixels); i += 4 {
		if pixels[i+3] != 255 {
			continue
		}
		if pixels[i] >= 220 && pixels[i+1] >= 220 && pixels[i+2] >= 220 {
			light++
		}
		if pixels[i] < 96 && pixels[i+1] < 128 && pixels[i+2] < 144 {
			ink++
		}
	}
	if light == 0 || ink == 0 {
		t.Fatalf("popup surface needs opaque background and legible items, got %d background and %d text pixels", light, ink)
	}
}
