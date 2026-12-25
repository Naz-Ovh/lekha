#+build linux

// KWin backend entry point, startup binding, config loading, and picks persistence.
package kwin

import "core:fmt"
import "core:strings"
import "lekha:config"
import "lekha:engine/dict"
import "lekha:engine/session"
import "lekha:store"
import "lekha:sys"
import "onaz:platform/linux/wayland"
import "onaz:platform/linux/xkb"

@(private)
PICKS_MAX_FILE_BYTES :: 4 * 1024 * 1024
@(private)
CONFIG_MAX_FILE_BYTES :: 64 * 1024
@(private)
STARTUP_TIMEOUT_MS :: i32(5000)

// run connects to Wayland, binds zwp_input_method_v1, and runs the epoll loop.
run :: proc() -> int {
	defer free_all(context.temp_allocator)
	s: State

	blob, blob_err := dict.blob_open(dict.EMBEDDED)
	if blob_err != .None {
		fmt.eprintfln("kwin: failed to open embedded dictionary: %v", blob_err)
		return 1
	}
	s.blob = blob

	data_dir, has_data_dir := sys.data_dir(context.allocator)
	defer if has_data_dir {
		delete(data_dir, context.allocator)
	}
	if has_data_dir {
		s.picks_path = strings.concatenate({data_dir, "/picks.bin"}, context.allocator)
	}
	defer if len(s.picks_path) > 0 {
		delete(s.picks_path, context.allocator)
	}

	s.picks = store.picks_create(context.allocator)
	if s.picks == nil {
		fmt.eprintln("kwin: failed to allocate picks store")
		return 1
	}
	defer store.picks_destroy(s.picks, context.allocator)
	load_picks(&s)

	cfg_dir, has_cfg_dir := sys.config_dir(context.allocator)
	defer if has_cfg_dir {
		delete(cfg_dir, context.allocator)
	}
	if has_cfg_dir {
		s.config_path = strings.concatenate({cfg_dir, "/config.toml"}, context.allocator)
	}
	defer if len(s.config_path) > 0 {
		delete(s.config_path, context.allocator)
	}
	s.cfg = load_config(s.config_path)

	s.session = session.session_create(&s.blob, s.picks, session_opts_from_config(s.cfg), context.allocator)
	if s.session == nil {
		fmt.eprintln("kwin: failed to create session")
		return 1
	}
	defer session.session_destroy(s.session, context.allocator)

	if err := xkb.load(&s.xkb); err != nil {
		fmt.eprintfln("kwin: failed to load libxkbcommon: %v", err)
		return 1
	}
	defer xkb.unload(&s.xkb)

	if err := wayland.connect(&s.conn, context.allocator); err != nil {
		fmt.eprintfln("kwin: Wayland connect failed: %v", err)
		return 1
	}
	defer {
		panel_destroy(&s)
		state_release_context(&s)
		wayland.close(&s.conn)
	}

	if !bind_globals(&s) {
		return 1
	}

	loop, lok := loop_open(&s, cfg_dir)
	if !lok {
		return 1
	}
	defer loop_close(&loop)

	rc := loop_run(&loop, &s)
	flush_picks_if_dirty(&s)
	return rc
}

@(private)
bind_globals :: proc(s: ^State) -> bool {
	reg, reg_err := wayland.get_registry(&s.conn)
	if reg_err != nil {
		fmt.eprintfln("kwin: get_registry failed: %v", reg_err)
		return false
	}
	s.registry = reg

	sync_cb, sync_err := wayland.sync(&s.conn)
	if sync_err != nil {
		fmt.eprintfln("kwin: initial sync failed: %v", sync_err)
		return false
	}
	if err := wayland.flush(&s.conn); err != nil {
		fmt.eprintfln("kwin: initial flush failed: %v", err)
		return false
	}

	done := false
	for !done {
		if err := wayland.wait_readable(&s.conn, STARTUP_TIMEOUT_MS); err != nil {
			fmt.eprintfln("kwin: startup wait failed: %v", err)
			return false
		}
		if _, err := wayland.read_events(&s.conn); err != nil {
			fmt.eprintfln("kwin: startup read failed: %v", err)
			return false
		}
		for {
			ev, ok, err := wayland.next_event(&s.conn)
			if err != nil {
				if err == wayland.Wayland_Error.Protocol_Error {
					fmt.eprintfln(
						"kwin: Wayland protocol error on obj=%d code=%d: %s",
						s.conn.error_object,
						s.conn.error_code,
						wayland.error_message(&s.conn),
					)
				} else {
					fmt.eprintfln("kwin: startup event error: %v", err)
				}
				return false
			}
			if !ok {
				break
			}
			if ev.object == sync_cb && ev.opcode == wayland.CALLBACK_DONE {
				done = true
				continue
			}
			if ev.object == s.registry && ev.opcode == wayland.REGISTRY_GLOBAL {
				if !bind_one_global(s, &ev) {
					return false
				}
			}
		}
	}

	if s.input_method_id == 0 {
		fmt.eprintln("kwin: compositor does not advertise zwp_input_method_v1")
		return false
	}
	return true
}

@(private)
bind_one_global :: proc(s: ^State, ev: ^wayland.Event) -> bool {
	g, err := wayland.read_global(ev)
	if err != .None {
		fmt.eprintfln("kwin: malformed registry global: %v", err)
		return false
	}
	target: ^u32
	want_version: u32
	switch g.interface {
	case wayland.ZWP_INPUT_METHOD_V1_INTERFACE:
		target = &s.input_method_id
		want_version = 1
	case WL_COMPOSITOR_INTERFACE:
		target = &s.compositor_id
		want_version = 6
	case WL_SHM_INTERFACE:
		target = &s.shm_id
		want_version = 1
	case wayland.ZWP_INPUT_PANEL_V1_INTERFACE:
		target = &s.input_panel_id
		want_version = 1
	case:
		return true
	}
	if target^ != 0 {
		return true
	}
	bind_version := min(g.version, want_version)
	id, berr := wayland.bind(&s.conn, s.registry, g.name, g.interface, bind_version)
	if berr != nil {
		fmt.eprintfln("kwin: failed to bind %s: %v", g.interface, berr)
		return false
	}
	target^ = id
	return true
}

@(private)
session_opts_from_config :: proc(cfg: config.Config) -> session.Options {
	return session.Options{
		layout         = .Avro,
		max_candidates = cfg.max_candidates,
		show_english   = cfg.show_english,
		autocorrect    = cfg.autocorrect,
		remember_picks = cfg.remember_picks,
	}
}

@(private)
load_config :: proc(path: string) -> config.Config {
	if len(path) == 0 {
		return config.DEFAULT
	}
	data, err := sys.read_file(path, CONFIG_MAX_FILE_BYTES, context.allocator)
	if err != nil {
		if err != .Not_Exist {
			fmt.eprintfln("kwin: failed to read config %s: %v", path, err)
		}
		return config.DEFAULT
	}
	defer delete(data, context.allocator)
	res := config.config_parse(string(data), context.allocator)
	for i in 0 ..< res.warning_count {
		w := res.warnings[i]
		fmt.eprintfln("kwin: config warning [%s]: %s", w.key, w.reason)
	}
	return res.config
}

// reload_config re-reads config.toml and updates live session options and panel layout.
reload_config :: proc(s: ^State) {
	old_orient := s.cfg.orientation
	s.cfg = load_config(s.config_path)
	session.session_set_options(s.session, session_opts_from_config(s.cfg))
	if s.cfg.orientation != old_orient && s.cand_count > 0 {
		s.cands_dirty = true
		panel_update(s)
	}
}

@(private)
load_picks :: proc(s: ^State) {
	if len(s.picks_path) == 0 {
		return
	}
	data, err := sys.read_file(s.picks_path, PICKS_MAX_FILE_BYTES, context.allocator)
	if err != nil {
		if err != .Not_Exist {
			fmt.eprintfln("kwin: failed to read picks %s: %v", s.picks_path, err)
		}
		return
	}
	defer delete(data, context.allocator)
	if !store.picks_decode(s.picks, data) {
		fmt.eprintfln("kwin: corrupt picks file %s; starting empty", s.picks_path)
	}
}

// flush_picks_if_dirty atomically persists picks when dirty.
flush_picks_if_dirty :: proc(s: ^State) {
	if s.picks == nil || len(s.picks_path) == 0 || !store.picks_dirty(s.picks) {
		return
	}
	data := store.picks_encode(s.picks, context.allocator)
	if data == nil {
		fmt.eprintln("kwin: failed to encode picks")
		return
	}
	defer delete(data, context.allocator)
	if err := sys.write_atomic(s.picks_path, data); err != nil {
		s.picks.dirty = true
		fmt.eprintfln("kwin: failed to write picks %s: %v", s.picks_path, err)
	}
}
