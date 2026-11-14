package languages

import "embed"

// FS embeds the Gettext .po translation catalogs (en base + de, es, fr, it, pt).
//
//go:embed *.po
var FS embed.FS
