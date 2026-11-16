//go:build !darwin && !windows

package i18n

func detectOSPreferredLanguages() []string {
	return nil
}
