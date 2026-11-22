//go:build linux

package main

import "github.com/go-gl/glfw/v3.4/glfw"

// configurePlatformWindowClass sets X11/XWayland WM_CLASS hints after GLFW has
// been initialized by Fyne so GNOME Shell (which runs Fyne via XWayland when
// server-side Wayland decorations are absent) and X11 docks match all windows
// to org.letsassist.LetsAssist.desktop.
func configurePlatformWindowClass(appID string) {
	if appID == "" {
		return
	}
	glfw.WindowHintString(glfw.X11ClassName, appID)
	glfw.WindowHintString(glfw.X11InstanceName, appID)
}
