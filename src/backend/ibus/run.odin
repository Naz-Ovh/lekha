#+build linux

// IBus backend entry point: loads dictionary, picks, config, and runs epoll loop.
package ibus

import "core:fmt"
import "core:strings"
import "lekha:engine/dict"
import "lekha:store"
import "lekha:sys"
import "onaz:platform/linux/dbus"

@(private)
PICKS_MAX_BYTES :: 4 * 1024 * 1024

// run loads state, connects to IBus, exports services, and blocks until exit.
run :: proc() -> int {
	defer free_all(context.temp_allocator)

	blob, berr := dict.blob_open(dict.EMBEDDED)
	if berr != .None {
		fmt.eprintfln("ibus: failed to open dictionary blob: %v", berr)
		return 1
	}

	picks := store.picks_create(context.allocator)
	if picks == nil {
		fmt.eprintln("ibus: failed to allocate picks store")
		return 1
	}
	defer store.picks_destroy(picks, context.allocator)

	picks_path := load_picks(picks)
	defer if len(picks_path) > 0 {
		delete(picks_path, context.allocator)
	}

	cfg_dir := ""
	if dir, ok := sys.config_dir(context.allocator); ok {
		cfg_dir = dir
	}
	defer if len(cfg_dir) > 0 {
		delete(cfg_dir, context.allocator)
	}
	cfg := load_config(cfg_dir, context.allocator)

	conn, ok := bus_connect()
	if !ok {
		fmt.eprintln("ibus: failed to connect to IBus daemon")
		return 1
	}
	defer dbus.close(&conn)

	if !request_component_name(&conn) {
		return 1
	}

	svc: Service
	service_init(&svc, &conn, &blob, picks, cfg, picks_path, cfg_dir, context.allocator)
	defer service_destroy(&svc)

	if !register_factory(&svc) {
		return 1
	}
	fmt.eprintfln("ibus: ready as %s", COMPONENT_NAME)
	return run_event_loop(&svc)
}

@(private)
load_picks :: proc(picks: ^store.Picks) -> string {
	dir, ok := sys.data_dir(context.allocator)
	if !ok {
		fmt.eprintln("ibus: data directory unavailable, starting with empty picks")
		return ""
	}
	defer delete(dir, context.allocator)

	picks_path, perr := strings.concatenate({dir, "/picks.bin"}, context.allocator)
	if perr != .None {
		fmt.eprintfln("ibus: failed to build picks path: %v", perr)
		return ""
	}

	data, rerr := sys.read_file(picks_path, PICKS_MAX_BYTES, context.allocator)
	if rerr != nil {
		fmt.eprintfln("ibus: picks not loaded (%s: %v), starting empty", picks_path, rerr)
		return picks_path
	}
	defer delete(data, context.allocator)

	if !store.picks_decode(picks, data) {
		fmt.eprintfln("ibus: picks corrupt (%s), starting empty", picks_path)
	}
	return picks_path
}
