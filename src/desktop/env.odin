#+build linux

package desktop

import "core:os"
import "core:strings"

// Linux distribution family for install hints.
Family :: enum u8 {
	Unknown,
	Debian,
	Fedora,
	Arch,
	Suse,
}

// Desktop environment family.
Desktop :: enum u8 {
	Other,
	Gnome,
	Kde,
}

// Detected session environment.
Env :: struct {
	family:     Family,
	distro_id:  string,
	desktop:    Desktop,
	wayland:    bool,
	home:       string,
	exe_path:   string,
	is_root:    bool,
}

@(private)
ascii_is_space :: proc(c: byte) -> bool {
	return c == ' ' || c == '\t' || c == '\r' || c == '\n'
}

@(private)
trim_ascii_space :: proc(s: string) -> string {
	a := 0
	b := len(s)
	for a < b && ascii_is_space(s[a]) {
		a += 1
	}
	for b > a && ascii_is_space(s[b - 1]) {
		b -= 1
	}
	return s[a:b]
}

@(private)
unquote_value :: proc(s: string) -> string {
	if len(s) >= 2 && (s[0] == '"' || s[0] == '\'') && s[len(s) - 1] == s[0] {
		return s[1 : len(s) - 1]
	}
	return s
}

@(private)
family_from_word :: proc(word: string) -> Family {
	if strings.equal_fold(word, "ubuntu") ||
	   strings.equal_fold(word, "debian") ||
	   strings.equal_fold(word, "linuxmint") ||
	   strings.equal_fold(word, "pop") {
		return .Debian
	}
	if strings.equal_fold(word, "fedora") ||
	   strings.equal_fold(word, "rhel") ||
	   strings.equal_fold(word, "centos") {
		return .Fedora
	}
	if strings.equal_fold(word, "arch") ||
	   strings.equal_fold(word, "manjaro") ||
	   strings.equal_fold(word, "endeavouros") {
		return .Arch
	}
	if len(word) >= 8 && strings.equal_fold(word[:8], "opensuse") {
		return .Suse
	}
	if strings.equal_fold(word, "suse") || strings.equal_fold(word, "sles") {
		return .Suse
	}
	return .Unknown
}

// Parse os-release text; ID wins, then words in ID_LIKE. Pure.
parse_os_release :: proc(text: string) -> (family: Family, id: string) {
	raw_id := ""
	id_like := ""
	rest := text
	for len(rest) > 0 {
		line := rest
		for i in 0 ..< len(rest) {
			if rest[i] == '\n' {
				line = rest[:i]
				rest = rest[i + 1:]
				break
			}
			if i == len(rest) - 1 {
				rest = ""
			}
		}
		line = trim_ascii_space(line)
		if len(line) == 0 || line[0] == '#' {
			continue
		}
		eq := -1
		for i in 0 ..< len(line) {
			if line[i] == '=' {
				eq = i
				break
			}
		}
		if eq < 0 {
			continue
		}
		key := trim_ascii_space(line[:eq])
		value := unquote_value(trim_ascii_space(line[eq + 1:]))
		switch key {
		case "ID":
			raw_id = value
		case "ID_LIKE":
			id_like = value
		}
	}

	if raw_id != "" {
		f := family_from_word(raw_id)
		if f != .Unknown {
			return f, raw_id
		}
	}
	words := id_like
	for len(words) > 0 {
		start := 0
		for start < len(words) && ascii_is_space(words[start]) {
			start += 1
		}
		if start >= len(words) {
			break
		}
		end := start
		for end < len(words) && !ascii_is_space(words[end]) {
			end += 1
		}
		f := family_from_word(words[start:end])
		if f != .Unknown {
			return f, raw_id
		}
		words = words[end:]
	}
	return .Unknown, raw_id
}

@(private)
contains_fold :: proc(haystack, needle: string) -> bool {
	if len(needle) == 0 {
		return true
	}
	if len(needle) > len(haystack) {
		return false
	}
	for i in 0 ..= len(haystack) - len(needle) {
		if strings.equal_fold(haystack[i : i + len(needle)], needle) {
			return true
		}
	}
	return false
}

// Parse XDG_CURRENT_DESKTOP; ':'-separated, case-insensitive. Pure.
parse_desktop :: proc(xdg_current_desktop: string) -> Desktop {
	rest := xdg_current_desktop
	for len(rest) > 0 {
		token := rest
		for i in 0 ..< len(rest) {
			if rest[i] == ':' {
				token = rest[:i]
				rest = rest[i + 1:]
				break
			}
			if i == len(rest) - 1 {
				rest = ""
			}
		}
		if contains_fold(token, "gnome") {
			return .Gnome
		}
		if contains_fold(token, "kde") {
			return .Kde
		}
	}
	return .Other
}

// Read os-release, environment variables, /proc/self/exe and euid.
env_detect :: proc(allocator := context.allocator) -> (Env, bool) {
	env := Env{}

	if data, err := os.read_entire_file("/etc/os-release", allocator); err == nil {
		defer delete(data, allocator)
		family, id := parse_os_release(string(data))
		env.family = family
		if id != "" {
			cloned, clone_err := strings.clone(id, allocator)
			if clone_err != nil {
				return {}, false
			}
			env.distro_id = cloned
		}
	}

	if xdg, found := os.lookup_env_alloc("XDG_CURRENT_DESKTOP", allocator); found {
		env.desktop = parse_desktop(xdg)
		delete(xdg, allocator)
	}
	if session, found := os.lookup_env_alloc("XDG_SESSION_TYPE", allocator); found {
		env.wayland = strings.equal_fold(session, "wayland")
		delete(session, allocator)
	}

	if home, found := os.lookup_env_alloc("HOME", allocator); found {
		env.home = home
	} else if dir, err := os.user_home_dir(allocator); err == nil {
		env.home = dir
	}

	if exe, err := os.read_link("/proc/self/exe", allocator); err == nil {
		env.exe_path = exe
	}

	env.is_root = os.get_euid() == 0
	return env, true
}
