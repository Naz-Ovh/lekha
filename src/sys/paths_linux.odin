#+build linux
package sys

import "core:os"
import "core:strings"

@(private)
xdg_dir :: proc(env_key, home_suffix: string, allocator := context.allocator) -> (string, bool) {
	base, found := os.lookup_env(env_key, allocator)
	if found && len(base) > 0 {
		path := strings.concatenate({base, "/lekha"}, allocator)
		delete(base, allocator)
		if path == "" {
			return "", false
		}
		return path, true
	}
	if found {
		delete(base, allocator)
	}

	home, home_found := os.lookup_env("HOME", allocator)
	if !home_found || len(home) == 0 {
		if home_found {
			delete(home, allocator)
		}
		return "", false
	}
	path := strings.concatenate({home, home_suffix, "/lekha"}, allocator)
	delete(home, allocator)
	if path == "" {
		return "", false
	}
	return path, true
}

// Returns $XDG_DATA_HOME/lekha or ~/.local/share/lekha.
data_dir :: proc(allocator := context.allocator) -> (string, bool) {
	return xdg_dir("XDG_DATA_HOME", "/.local/share", allocator)
}

// Returns $XDG_CONFIG_HOME/lekha or ~/.config/lekha.
config_dir :: proc(allocator := context.allocator) -> (string, bool) {
	return xdg_dir("XDG_CONFIG_HOME", "/.config", allocator)
}
