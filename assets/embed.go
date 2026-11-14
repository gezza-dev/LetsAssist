package assets

import (
	_ "embed"

	"fyne.io/fyne/v2"
)

//go:embed app-icon/linux/256.png
var appIcon256PNG []byte

//go:embed remote-toolbar/control-actions.svg
var toolbarControlSVG []byte

//go:embed remote-toolbar/disconnect.svg
var toolbarDisconnectSVG []byte

//go:embed remote-toolbar/display-settings.svg
var toolbarDisplaySVG []byte

//go:embed remote-toolbar/file-transfer.svg
var toolbarFilesSVG []byte

//go:embed remote-toolbar/full-screen.svg
var toolbarFullscreenSVG []byte

var (
	AppIconResource           = fyne.NewStaticResource("letsassist-256.png", appIcon256PNG)
	ToolbarControlResource    = fyne.NewStaticResource("control-actions.svg", toolbarControlSVG)
	ToolbarDisconnectResource = fyne.NewStaticResource("disconnect.svg", toolbarDisconnectSVG)
	ToolbarDisplayResource    = fyne.NewStaticResource("display-settings.svg", toolbarDisplaySVG)
	ToolbarFilesResource      = fyne.NewStaticResource("file-transfer.svg", toolbarFilesSVG)
	ToolbarFullscreenResource = fyne.NewStaticResource("full-screen.svg", toolbarFullscreenSVG)
)
