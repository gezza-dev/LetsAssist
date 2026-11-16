package main

import (
	"errors"
	"testing"

	"fyne.io/fyne/v2"

	"github.com/LetsAssistProject/letsassist/internal/platform"
)

func TestRestartElevatedQuitsOnlyAfterSuccessfulLaunch(t *testing.T) {
	for _, tc := range []struct {
		name      string
		launchErr error
		wantQuit  bool
	}{
		{name: "accepted", wantQuit: true},
		{name: "declined", launchErr: errors.New("elevation declined")},
	} {
		t.Run(tc.name, func(t *testing.T) {
			app := &elevationTestApp{}
			privileges := elevationTestPrivileges{launch: func() error {
				if app.quit {
					t.Fatal("quit before attempting elevation")
				}
				return tc.launchErr
			}}
			a := &letsAssistApp{fyneApp: app, plat: elevationTestProvider{privileges: privileges}}

			a.restartElevated()
			if app.quit != tc.wantQuit {
				t.Fatalf("quit = %v, want %v", app.quit, tc.wantQuit)
			}
		})
	}
}

type elevationTestApp struct {
	fyne.App
	quit bool
}

func (a *elevationTestApp) Quit() { a.quit = true }

type elevationTestProvider struct {
	platform.Provider
	privileges platform.PrivilegeManager
}

func (p elevationTestProvider) Privileges() platform.PrivilegeManager { return p.privileges }

type elevationTestPrivileges struct {
	platform.NoopPrivileges
	launch func() error
}

func (p elevationTestPrivileges) RestartElevated([]string) error { return p.launch() }
