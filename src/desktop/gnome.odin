#+build linux

package desktop

import "core:fmt"
import "core:os"
import "core:strings"
import "lekha:config"
import "lekha:version"

@(private)
GNOME_XML_TEMPLATE :: #load("../../install/lekha.xml.in", string)

// IBus 1.5.34 has no per-user component dir; always install system-wide (docs/ibus-notes.md §7).
@(private)
GNOME_COMPONENT_PATH :: "/usr/share/ibus/component/lekha.xml"

@(private)
GNOME_ENGINE_AVRO :: "lekha-avro"

@(private)
GNOME_ENGINE_PROBHAT :: "lekha-probhat"

@(private)
GNOME_LEKHA_PREFIX :: "lekha-"

@(private)
GNOME_EMPTY_SOURCES :: "@a(ss) []"

@(private)
GNOME_SWITCH_NOTE :: "Switch layouts with Super+Space."

@(private)
MAX_INPUT_SOURCES :: 128

@(private, rodata)
GNOME_IBUS_RESTART_ARGV := [2]string{"ibus", "restart"}

@(private)
parse_quoted :: proc(s: string) -> (val: string, rest: string, ok: bool) {
	if len(s) < 2 || (s[0] != '\'' && s[0] != '"') {
		return "", "", false
	}
	quote := s[0]
	i := 1
	for i < len(s) {
		if s[i] == '\\' && i + 1 < len(s) {
			i += 2
			continue
		}
		if s[i] == quote {
			return s[1:i], s[i + 1:], true
		}
		i += 1
	}
	return "", "", false
}

@(private)
skip_space :: proc(s: string) -> string {
	i := 0
	for i < len(s) && ascii_is_space(s[i]) {
		i += 1
	}
	return s[i:]
}

// Parses a gvariant a(ss) input-sources string into out, borrowing slices from gvariant_text.
parse_sources :: proc(gvariant_text: string, out: [][2]string) -> (n: int, ok: bool) {
	s := trim_ascii_space(gvariant_text)
	if len(s) == 0 {
		return 0, false
	}
	if strings.has_prefix(s, "@a(ss)") {
		s = skip_space(s[len("@a(ss)"):])
	}
	if len(s) == 0 || s[0] != '[' {
		return 0, false
	}
	s = skip_space(s[1:])
	if len(s) == 0 {
		return 0, false
	}
	if s[0] == ']' {
		s = skip_space(s[1:])
		if len(s) != 0 {
			return 0, false
		}
		return 0, true
	}

	for {
		if len(s) == 0 || s[0] != '(' {
			return 0, false
		}
		s = skip_space(s[1:])
		first, after_first, first_ok := parse_quoted(s)
		if !first_ok {
			return 0, false
		}
		s = skip_space(after_first)
		if len(s) == 0 || s[0] != ',' {
			return 0, false
		}
		s = skip_space(s[1:])
		second, after_second, second_ok := parse_quoted(s)
		if !second_ok {
			return 0, false
		}
		s = skip_space(after_second)
		if len(s) == 0 || s[0] != ')' {
			return 0, false
		}
		if n >= len(out) {
			return 0, false
		}
		out[n] = [2]string{first, second}
		n += 1

		s = skip_space(s[1:])
		if len(s) == 0 {
			return 0, false
		}
		if s[0] == ',' {
			s = skip_space(s[1:])
			continue
		}
		if s[0] == ']' {
			s = skip_space(s[1:])
			if len(s) != 0 {
				return 0, false
			}
			return n, true
		}
		return 0, false
	}
}

@(private)
append_checked :: proc(buf: []byte, pos: int, s: string) -> (next: int, overflow: bool) {
	if pos + len(s) > len(buf) {
		n := append_text(buf, pos, s)
		return n, true
	}
	return pos + copy(buf[pos:], s), false
}

@(private)
append_gvariant_str :: proc(buf: []byte, pos: int, val: string) -> (next: int, overflow: bool) {
	has_single := strings.contains_rune(val, '\'')
	has_double := strings.contains_rune(val, '"')
	p := pos
	ov := false
	if !has_single {
		p, ov = append_checked(buf, p, "'")
		if ov {
			return p, true
		}
		p, ov = append_checked(buf, p, val)
		if ov {
			return p, true
		}
		return append_checked(buf, p, "'")
	}
	if !has_double {
		p, ov = append_checked(buf, p, "\"")
		if ov {
			return p, true
		}
		p, ov = append_checked(buf, p, val)
		if ov {
			return p, true
		}
		return append_checked(buf, p, "\"")
	}
	p, ov = append_checked(buf, p, "'")
	if ov {
		return p, true
	}
	for i in 0 ..< len(val) {
		ch := val[i]
		if ch == '\'' || ch == '\\' {
			p, ov = append_checked(buf, p, "\\")
			if ov {
				return p, true
			}
		}
		if p >= len(buf) {
			return p, true
		}
		buf[p] = ch
		p += 1
	}
	return append_checked(buf, p, "'")
}

@(private)
format_sources_checked :: proc(src: [][2]string, buf: []byte) -> (s: string, overflow: bool) {
	if len(src) == 0 {
		n, ov := append_checked(buf, 0, GNOME_EMPTY_SOURCES)
		return string(buf[:n]), ov
	}
	pos := 0
	ov := false
	pos, ov = append_checked(buf, pos, "[")
	if ov {
		return string(buf[:pos]), true
	}
	for entry, idx in src {
		if idx > 0 {
			pos, ov = append_checked(buf, pos, ", ")
			if ov {
				return string(buf[:pos]), true
			}
		}
		pos, ov = append_checked(buf, pos, "(")
		if ov {
			return string(buf[:pos]), true
		}
		pos, ov = append_gvariant_str(buf, pos, entry[0])
		if ov {
			return string(buf[:pos]), true
		}
		pos, ov = append_checked(buf, pos, ", ")
		if ov {
			return string(buf[:pos]), true
		}
		pos, ov = append_gvariant_str(buf, pos, entry[1])
		if ov {
			return string(buf[:pos]), true
		}
		pos, ov = append_checked(buf, pos, ")")
		if ov {
			return string(buf[:pos]), true
		}
	}
	pos, ov = append_checked(buf, pos, "]")
	return string(buf[:pos]), ov
}

// Formats input sources as a gvariant a(ss) literal into buf without allocating.
format_sources :: proc(src: [][2]string, buf: []byte) -> string {
	s, _ := format_sources_checked(src, buf)
	return s
}

@(private)
is_lekha_source :: proc(entry: [2]string) -> bool {
	return entry[0] == "ibus" && strings.has_prefix(entry[1], GNOME_LEKHA_PREFIX)
}

@(private)
sources_equal :: proc(a, b: [][2]string) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i in 0 ..< len(a) {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

@(private, require_results)
gnome_xml_content :: proc(exe_path: string) -> (content: string, ok: bool) {
	with_exec, exec_alloc := strings.replace_all(GNOME_XML_TEMPLATE, "@EXEC@", exe_path)
	if !exec_alloc {
		return "", false
	}
	rendered, ver_alloc := strings.replace_all(with_exec, "@VERSION@", version.current())
	if ver_alloc {
		delete(with_exec)
		return rendered, true
	}
	return with_exec, true
}

@(private, require_results)
gnome_gsettings_set_argv :: proc(next: [][2]string) -> (argv: []string, ok: bool) {
	buf: [4096]byte
	formatted, overflow := format_sources_checked(next, buf[:])
	if overflow {
		return nil, false
	}
	cloned_val, val_err := strings.clone(formatted)
	if val_err != nil {
		return nil, false
	}
	out, argv_err := make([]string, 5)
	if argv_err != nil {
		delete(cloned_val)
		return nil, false
	}
	out[0] = "gsettings"
	out[1] = "set"
	out[2] = "org.gnome.desktop.input-sources"
	out[3] = "sources"
	out[4] = cloned_val
	return out, true
}

@(private, require_results)
gnome_read_sources :: proc() -> (text: string, ok: bool) {
	desc := os.Process_Desc{
		command = {"gsettings", "get", "org.gnome.desktop.input-sources", "sources"},
	}
	state, stdout, stderr, err := os.process_exec(desc, context.allocator)
	defer delete(stderr)
	if err != nil {
		delete(stdout)
		fmt.eprintfln("error: failed to run gsettings: %v", err)
		return "", false
	}
	if !state.exited || !state.success || state.exit_code != 0 {
		delete(stdout)
		if len(stderr) > 0 {
			fmt.eprintfln("error: gsettings failed: %s", trim_ascii_space(string(stderr)))
		} else {
			fmt.eprintfln("error: gsettings exited with code %d", state.exit_code)
		}
		return "", false
	}
	return string(stdout), true
}

@(private)
gnome_build_setup_sources :: proc(
	cur: [][2]string,
	cfg: config.Config,
	out: ^[MAX_INPUT_SOURCES][2]string,
) -> (n: int, ok: bool) {
	has_avro := false
	has_probhat := false
	for entry in cur {
		if is_lekha_source(entry) {
			if entry[1] == GNOME_ENGINE_AVRO && cfg.avro && !has_avro {
				out[n] = entry
				n += 1
				has_avro = true
			} else if entry[1] == GNOME_ENGINE_PROBHAT && cfg.probhat && !has_probhat {
				out[n] = entry
				n += 1
				has_probhat = true
			}
			continue
		}
		if n >= len(out) {
			return 0, false
		}
		out[n] = entry
		n += 1
	}
	if cfg.avro && !has_avro {
		if n >= len(out) {
			return 0, false
		}
		out[n] = [2]string{"ibus", GNOME_ENGINE_AVRO}
		n += 1
	}
	if cfg.probhat && !has_probhat {
		if n >= len(out) {
			return 0, false
		}
		out[n] = [2]string{"ibus", GNOME_ENGINE_PROBHAT}
		n += 1
	}
	return n, true
}

// Appends GNOME setup actions using current_gvariant. Allocates Write_File.path/content and
// gsettings Run.argv (including argv[4]); ibus restart argv and notes entries are static.
@(private)
gnome_setup_with_sources :: proc(
	env: Env,
	cfg: config.Config,
	system: bool,
	current_gvariant: string,
	p: ^Plan,
) -> bool {
	_ = system
	if p == nil || len(env.exe_path) == 0 {
		return false
	}
	cur: [MAX_INPUT_SOURCES][2]string
	cur_len, parsed := parse_sources(current_gvariant, cur[:])
	if !parsed {
		return false
	}
	next: [MAX_INPUT_SOURCES][2]string
	next_len, built := gnome_build_setup_sources(cur[:cur_len], cfg, &next)
	if !built {
		return false
	}

	path, path_err := strings.clone(GNOME_COMPONENT_PATH)
	if path_err != nil {
		return false
	}
	content, content_ok := gnome_xml_content(env.exe_path)
	if !content_ok {
		delete(path)
		return false
	}

	changed := !sources_equal(cur[:cur_len], next[:next_len])
	gset_argv: []string
	if changed {
		argv_ok: bool
		gset_argv, argv_ok = gnome_gsettings_set_argv(next[:next_len])
		if !argv_ok {
			delete(content)
			delete(path)
			return false
		}
	}

	start_actions := len(p.actions)
	start_notes := len(p.notes)
	if _, err := append(&p.actions, Write_File{path = path, content = content, sudo = !env.is_root}); err != nil {
		if changed {
			delete(gset_argv[4])
			delete(gset_argv)
		}
		delete(content)
		delete(path)
		return false
	}
	if _, err := append(&p.actions, Run{argv = GNOME_IBUS_RESTART_ARGV[:]}); err != nil {
		resize(&p.actions, start_actions)
		if changed {
			delete(gset_argv[4])
			delete(gset_argv)
		}
		delete(content)
		delete(path)
		return false
	}
	if changed {
		if _, err := append(&p.actions, Run{argv = gset_argv}); err != nil {
			resize(&p.actions, start_actions)
			delete(gset_argv[4])
			delete(gset_argv)
			delete(content)
			delete(path)
			return false
		}
	}
	if _, err := append(&p.notes, GNOME_SWITCH_NOTE); err != nil {
		resize(&p.actions, start_actions)
		resize(&p.notes, start_notes)
		if changed {
			delete(gset_argv[4])
			delete(gset_argv)
		}
		delete(content)
		delete(path)
		return false
	}
	return true
}

// Appends GNOME removal actions using current_gvariant. Allocates Remove_File.path and
// optional gsettings Run.argv (including argv[4]); ibus restart argv is static.
@(private)
gnome_remove_with_sources :: proc(
	env: Env,
	system: bool,
	current_gvariant: string,
	p: ^Plan,
) -> bool {
	_ = system
	if p == nil {
		return false
	}
	cur: [MAX_INPUT_SOURCES][2]string
	cur_len, parsed := parse_sources(current_gvariant, cur[:])
	if !parsed {
		return false
	}
	next: [MAX_INPUT_SOURCES][2]string
	next_len := 0
	for entry in cur[:cur_len] {
		if is_lekha_source(entry) {
			continue
		}
		next[next_len] = entry
		next_len += 1
	}

	path, path_err := strings.clone(GNOME_COMPONENT_PATH)
	if path_err != nil {
		return false
	}

	changed := !sources_equal(cur[:cur_len], next[:next_len])
	gset_argv: []string
	if changed {
		argv_ok: bool
		gset_argv, argv_ok = gnome_gsettings_set_argv(next[:next_len])
		if !argv_ok {
			delete(path)
			return false
		}
	}

	start_actions := len(p.actions)
	if changed {
		if _, err := append(&p.actions, Run{argv = gset_argv}); err != nil {
			delete(gset_argv[4])
			delete(gset_argv)
			delete(path)
			return false
		}
	}
	if _, err := append(&p.actions, Remove_File{path = path, sudo = !env.is_root}); err != nil {
		resize(&p.actions, start_actions)
		if changed {
			delete(gset_argv[4])
			delete(gset_argv)
		}
		delete(path)
		return false
	}
	if _, err := append(&p.actions, Run{argv = GNOME_IBUS_RESTART_ARGV[:]}); err != nil {
		resize(&p.actions, start_actions)
		if changed {
			delete(gset_argv[4])
			delete(gset_argv)
		}
		delete(path)
		return false
	}
	return true
}

// Reads GNOME input sources via gsettings and appends GNOME setup actions to p.
gnome_setup :: proc(env: Env, cfg: config.Config, system: bool, p: ^Plan) -> bool {
	if p == nil {
		return false
	}
	sources, ok := gnome_read_sources()
	if !ok {
		return false
	}
	defer delete(sources)
	return gnome_setup_with_sources(env, cfg, system, sources, p)
}

// Reads GNOME input sources via gsettings and appends GNOME removal actions to p.
gnome_remove :: proc(env: Env, system: bool, p: ^Plan) -> bool {
	if p == nil {
		return false
	}
	sources, ok := gnome_read_sources()
	if !ok {
		return false
	}
	defer delete(sources)
	return gnome_remove_with_sources(env, system, sources, p)
}
