package theme

import "testing"

func TestApplyNativeAppearanceSafeHeadless(t *testing.T) {
	// Must be safe to invoke in headless tests without an initialized NSApp.
	ApplyNativeAppearance(ModeDark)
	ApplyNativeAppearance(ModeLight)
	ApplyNativeAppearance(ModeSystem)
	ConfigureNativeWindow(nil)
}
