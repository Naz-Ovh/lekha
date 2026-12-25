// Single source of truth for the Lekha version.
package version

import "core:strings"

@(private)
CONFIG_VERSION :: #config(LEKHA_VERSION, "")

@(private)
RAW_VERSION_FILE :: #load("../../VERSION", string)

// Returns -define:LEKHA_VERSION when provided, otherwise the trimmed VERSION file.
current :: proc() -> string {
	if len(CONFIG_VERSION) > 0 {
		return strings.trim_space(CONFIG_VERSION)
	}
	return strings.trim_space(RAW_VERSION_FILE)
}
