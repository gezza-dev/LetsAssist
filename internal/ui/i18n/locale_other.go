//go:build !darwin

package i18n

func detectOSPreferredLanguage() string {
	return ""
}
