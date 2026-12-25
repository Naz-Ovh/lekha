#+build linux

package desktop

import "core:dynlib"
import "core:os"
import "core:strings"

// One environment health check result; all fields are static literals.
Check :: struct {
	name:   string,
	ok:     bool,
	detail: string,
	fix:    string, // exact shell command, or ""
}

@(private)
Fix_Need :: enum u8 {
	Ibus,
	Bangla_Font,
	Kde_Libs,
}

@(private)
KDE_LIBS := [4]struct {
	soname: string,
	name:   string,
}{
	{soname = "libharfbuzz.so.0", name = "Library libharfbuzz.so.0"},
	{soname = "libfreetype.so.6", name = "Library libfreetype.so.6"},
	{soname = "libfontconfig.so.1", name = "Library libfontconfig.so.1"},
	{soname = "libxkbcommon.so.0", name = "Library libxkbcommon.so.0"},
}

@(private)
fix_command :: proc(need: Fix_Need, family: Family) -> string {
	switch need {
	case .Ibus:
		switch family {
		case .Debian:
			return "sudo apt install ibus"
		case .Fedora:
			return "sudo dnf install ibus"
		case .Arch:
			return "sudo pacman -S ibus"
		case .Suse:
			return "sudo zypper install ibus"
		case .Unknown:
			return "(adapt to your distro) sudo apt install ibus"
		}
	case .Bangla_Font:
		switch family {
		case .Debian:
			return "sudo apt install fonts-noto-core"
		case .Fedora:
			return "sudo dnf install google-noto-sans-bengali-fonts"
		case .Arch:
			return "sudo pacman -S noto-fonts"
		case .Suse:
			return "sudo zypper install google-noto-sans-bengali-fonts"
		case .Unknown:
			return "(adapt to your distro) sudo apt install fonts-noto-core"
		}
	case .Kde_Libs:
		switch family {
		case .Debian:
			return "sudo apt install libharfbuzz0b libfreetype6 libfontconfig1 libxkbcommon0"
		case .Fedora:
			return "sudo dnf install harfbuzz freetype fontconfig libxkbcommon"
		case .Arch:
			return "sudo pacman -S harfbuzz freetype2 fontconfig libxkbcommon"
		case .Suse:
			return "sudo zypper install libharfbuzz0 libfreetype6 libfontconfig1 libxkbcommon0"
		case .Unknown:
			return "(adapt to your distro) sudo apt install libharfbuzz0b libfreetype6 libfontconfig1 libxkbcommon0"
		}
	}
	return ""
}

@(private)
push_check :: proc(buf: []Check, n: ^int, c: Check) -> bool {
	if n^ >= len(buf) {
		return false
	}
	buf[n^] = c
	n^ += 1
	return true
}

@(private)
check_wayland :: proc(env: Env) -> Check {
	if env.wayland {
		return Check{
			name   = "Wayland session",
			ok     = true,
			detail = "Wayland",
		}
	}
	return Check{
		name   = "Wayland session",
		ok     = false,
		detail = "not a Wayland session (Lekha is Wayland-only)",
	}
}

@(private)
check_desktop :: proc(env: Env) -> Check {
	switch env.desktop {
	case .Gnome:
		return Check{name = "Desktop environment", ok = true, detail = "GNOME"}
	case .Kde:
		return Check{name = "Desktop environment", ok = true, detail = "KDE"}
	case .Other:
		return Check{
			name   = "Desktop environment",
			ok     = false,
			detail = "unsupported desktop (need GNOME or KDE)",
		}
	}
	return Check{name = "Desktop environment", ok = false, detail = "unsupported desktop"}
}

@(private)
is_digits :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for i in 0 ..< len(s) {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}

@(private)
proc_running :: proc(target: string) -> bool {
	dir, oerr := os.open("/proc")
	if oerr != nil {
		return false
	}
	defer os.close(dir)

	it := os.read_directory_iterator_create(dir)
	defer os.read_directory_iterator_destroy(&it)

	path_buf: [64]byte
	comm_buf: [64]byte
	for info in os.read_directory_iterator(&it) {
		if !is_digits(info.name) {
			continue
		}
		if len("/proc/") + len(info.name) + len("/comm") > len(path_buf) {
			continue
		}
		pos := append_text(path_buf[:], 0, "/proc/")
		pos = append_text(path_buf[:], pos, info.name)
		pos = append_text(path_buf[:], pos, "/comm")
		f, ferr := os.open(string(path_buf[:pos]))
		if ferr != nil {
			continue
		}
		n, rerr := os.read(f, comm_buf[:])
		os.close(f)
		if rerr != nil && rerr != .EOF {
			continue
		}
		if n <= 0 {
			continue
		}
		if trim_ascii_space(string(comm_buf[:n])) == target {
			return true
		}
	}
	return false
}

@(private, require_results)
run_capture :: proc(argv: []string) -> (stdout: string, ok: bool) {
	desc := os.Process_Desc{command = argv}
	state, out, err_out, err := os.process_exec(desc, context.allocator)
	defer delete(err_out)
	if err != nil {
		delete(out)
		return "", false
	}
	if !state.exited || !state.success || state.exit_code != 0 {
		delete(out)
		return "", false
	}
	return string(out), true
}

@(private)
gnome_has_lekha_source :: proc() -> bool {
	out, ok := run_capture({"gsettings", "get", "org.gnome.desktop.input-sources", "sources"})
	if !ok {
		return false
	}
	defer delete(out)

	parsed: [MAX_INPUT_SOURCES][2]string
	n, parsed_ok := parse_sources(out, parsed[:])
	if !parsed_ok {
		return false
	}
	for entry in parsed[:n] {
		if is_lekha_source(entry) {
			return true
		}
	}
	return false
}

@(private)
kde_input_method_ok :: proc(output: string) -> bool {
	trimmed := trim_ascii_space(output)
	return strings.has_suffix(trimmed, "lekha-kwin.desktop")
}

@(private)
kde_has_input_method :: proc() -> bool {
	out, ok := run_capture({"kreadconfig6", "--file", "kwinrc", "--group", "Wayland", "--key", "InputMethod"})
	if !ok {
		return false
	}
	defer delete(out)
	return kde_input_method_ok(out)
}

@(private)
has_bangla_font :: proc() -> bool {
	out, ok := run_capture({"fc-list", ":lang=bn"})
	if !ok {
		return false
	}
	defer delete(out)
	return len(trim_ascii_space(out)) > 0
}

@(private)
check_library :: proc(soname: string, display_name: string, family: Family) -> Check {
	lib, loaded := dynlib.load_library(soname, false, context.allocator)
	if loaded {
		dynlib.unload_library(lib)
		return Check{name = display_name, ok = true, detail = "loaded"}
	}
	return Check{
		name   = display_name,
		ok     = false,
		detail = "failed to load",
		fix    = fix_command(.Kde_Libs, family),
	}
}

@(private)
push_gnome_checks :: proc(env: Env, buf: []Check, n: ^int) -> bool {
	ibus_ok := proc_running("ibus-daemon")
	if !push_check(buf, n, Check{
		name   = "IBus daemon",
		ok     = ibus_ok,
		detail = "running" if ibus_ok else "ibus-daemon is not running",
		fix    = "" if ibus_ok else fix_command(.Ibus, env.family),
	}) {
		return false
	}

	comp_ok := os.exists(GNOME_COMPONENT_PATH)
	if !push_check(buf, n, Check{
		name   = "IBus component file",
		ok     = comp_ok,
		detail = GNOME_COMPONENT_PATH if comp_ok else "/usr/share/ibus/component/lekha.xml is missing",
		fix    = "" if comp_ok else "lekha setup",
	}) {
		return false
	}

	src_ok := gnome_has_lekha_source()
	return push_check(buf, n, Check{
		name   = "GNOME input source",
		ok     = src_ok,
		detail = "lekha-* source enabled" if src_ok else "no lekha-* source enabled",
		fix    = "" if src_ok else "lekha setup",
	})
}

@(private)
push_kde_checks :: proc(buf: []Check, n: ^int) -> bool {
	kwin_ok := proc_running("kwin_wayland")
	if !push_check(buf, n, Check{
		name   = "KWin Wayland",
		ok     = kwin_ok,
		detail = "running" if kwin_ok else "kwin_wayland is not running",
	}) {
		return false
	}

	im_ok := kde_has_input_method()
	return push_check(buf, n, Check{
		name   = "KWin InputMethod",
		ok     = im_ok,
		detail = "points to lekha-kwin.desktop" if im_ok else "InputMethod does not point to lekha-kwin.desktop",
		fix    = "" if im_ok else "lekha setup",
	})
}

// Runs environment health checks for env into buf and returns the number written.
doctor_checks :: proc(env: Env, buf: []Check) -> int {
	n := 0
	if !push_check(buf, &n, check_wayland(env)) {
		return n
	}
	if !push_check(buf, &n, check_desktop(env)) {
		return n
	}

	switch env.desktop {
	case .Gnome:
		if !push_gnome_checks(env, buf, &n) {
			return n
		}
	case .Kde:
		if !push_kde_checks(buf, &n) {
			return n
		}
	case .Other:
	}

	font_ok := has_bangla_font()
	if !push_check(buf, &n, Check{
		name   = "Bangla font",
		ok     = font_ok,
		detail = "installed" if font_ok else "no Bangla font found (fc-list :lang=bn empty)",
		fix    = "" if font_ok else fix_command(.Bangla_Font, env.family),
	}) {
		return n
	}

	if env.desktop == .Kde {
		for entry in KDE_LIBS {
			if !push_check(buf, &n, check_library(entry.soname, entry.name, env.family)) {
				return n
			}
		}
	}
	return n
}
