#+build linux

// IBus component registration, app state, and Factory D-Bus object.
package ibus

import "base:runtime"
import "core:fmt"
import "core:strings"
import "lekha:config"
import "lekha:engine/dict"
import "lekha:engine/session"
import "lekha:store"
import "lekha:sys"
import "onaz:platform/linux/dbus"

COMPONENT_NAME :: "org.freedesktop.IBus.Lekha"
FACTORY_PATH :: "/org/freedesktop/IBus/Factory"
FACTORY_IFACE :: "org.freedesktop.IBus.Factory"
SERVICE_IFACE :: "org.freedesktop.IBus.Service"
ENGINE_PATH_PREFIX :: "/org/freedesktop/IBus/Engine/"

@(private)
DBUS_SERVICE :: "org.freedesktop.DBus"
@(private)
DBUS_PATH :: "/org/freedesktop/DBus"
@(private)
DBUS_IFACE :: "org.freedesktop.DBus"
@(private)
NAME_FLAG_ALLOW_REPLACEMENT :: u32(1 << 0)
@(private)
NAME_FLAG_REPLACE_EXISTING :: u32(1 << 1)
@(private)
REQUEST_NAME_TIMEOUT_MS :: i32(5000)
@(private)
CONFIG_MAX_BYTES :: 1 * 1024 * 1024

@(private)
factory_methods := [1]dbus.Method_Sig{
	{name = "CreateEngine", in_sig = "s", out_sig = "o"},
}

@(private)
service_methods := [1]dbus.Method_Sig{
	{name = "Destroy", in_sig = "", out_sig = ""},
}

// Service owns the live IBus component state, shared resources, and engines.
Service :: struct {
	conn:            ^dbus.Connection,
	allocator:       runtime.Allocator,
	blob:            ^dict.Blob,
	picks:           ^store.Picks,
	cfg:             config.Config,
	picks_path:      string,
	config_dir_path: string,
	engines:         [dynamic]^Engine,
	next_engine_id:  u64,
	running:         bool,
}

// service_init prepares svc to serve Factory and Engine objects on conn.
service_init :: proc(
	svc: ^Service,
	conn: ^dbus.Connection,
	blob: ^dict.Blob,
	picks: ^store.Picks,
	cfg: config.Config,
	picks_path: string,
	config_dir_path: string,
	allocator := context.allocator,
) {
	svc^ = Service{
		conn            = conn,
		allocator       = allocator,
		blob            = blob,
		picks           = picks,
		cfg             = cfg,
		picks_path      = picks_path,
		config_dir_path = config_dir_path,
		engines         = make([dynamic]^Engine, allocator),
		running         = true,
	}
}

// service_destroy releases all engine objects and sessions owned by svc.
service_destroy :: proc(svc: ^Service) {
	for eng in svc.engines {
		session.session_destroy(eng.session, svc.allocator)
		delete(eng.path, svc.allocator)
		delete(eng.name, svc.allocator)
		free(eng, svc.allocator)
	}
	delete(svc.engines)
	svc^ = {}
}

// layout_for_engine maps an IBus engine name to its session layout.
layout_for_engine :: proc(name: string) -> session.Layout {
	if name == "lekha-probhat" {
		return .Probhat
	}
	return .Avro
}

// session_options_for builds session options from config and a fixed layout.
session_options_for :: proc(cfg: config.Config, layout: session.Layout) -> session.Options {
	return session.Options{
		layout         = layout,
		max_candidates = cfg.max_candidates,
		show_english   = cfg.show_english,
		autocorrect    = cfg.autocorrect,
		remember_picks = cfg.remember_picks,
	}
}

// load_config reads and parses config_dir/config.toml, logging any warnings.
load_config :: proc(config_dir: string, allocator := context.allocator) -> config.Config {
	if len(config_dir) == 0 {
		return config.DEFAULT
	}
	cfg_path, perr := strings.concatenate({config_dir, "/config.toml"}, allocator)
	if perr != .None {
		fmt.eprintfln("ibus: failed to build config path: %v", perr)
		return config.DEFAULT
	}
	defer delete(cfg_path, allocator)

	data, rerr := sys.read_file(cfg_path, CONFIG_MAX_BYTES, allocator)
	if rerr != nil {
		if rerr != .Not_Exist {
			fmt.eprintfln("ibus: failed to read config %s: %v", cfg_path, rerr)
		}
		return config.DEFAULT
	}
	defer delete(data, allocator)

	res := config.config_parse(string(data), allocator)
	for i in 0 ..< res.warning_count {
		w := res.warnings[i]
		fmt.eprintfln("ibus: config warning (%s): %s", w.key, w.reason)
	}
	return res.config
}

// reload_config refreshes svc.cfg and updates every active engine session.
reload_config :: proc(svc: ^Service) {
	svc.cfg = load_config(svc.config_dir_path, svc.allocator)
	for eng in svc.engines {
		session.session_set_options(eng.session, session_options_for(svc.cfg, eng.layout))
	}
}

// save_dirty_picks writes picks.bin atomically if dirty, keeping dirty on failure.
save_dirty_picks :: proc(svc: ^Service) {
	if svc.picks == nil || len(svc.picks_path) == 0 {
		return
	}
	if !store.picks_dirty(svc.picks) {
		return
	}
	encoded := store.picks_encode(svc.picks, svc.allocator)
	if encoded == nil {
		fmt.eprintln("ibus: failed to encode picks")
		return
	}
	defer delete(encoded, svc.allocator)
	if err := sys.write_atomic(svc.picks_path, encoded); err != nil {
		svc.picks.dirty = true
		fmt.eprintfln("ibus: failed to save picks to %s: %v", svc.picks_path, err)
	}
}

// request_component_name claims COMPONENT_NAME on the IBus daemon bus.
@(require_results)
request_component_name :: proc(conn: ^dbus.Connection) -> bool {
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	dbus.w_string(&w, COMPONENT_NAME)
	dbus.w_u32(&w, NAME_FLAG_ALLOW_REPLACEMENT | NAME_FLAG_REPLACE_EXISTING)
	rep, err := dbus.call_method(
		conn,
		DBUS_SERVICE,
		DBUS_PATH,
		DBUS_IFACE,
		"RequestName",
		"su",
		dbus.writer_bytes(&w),
		REQUEST_NAME_TIMEOUT_MS,
	)
	if err != nil {
		fmt.eprintfln("ibus: RequestName failed: %v", err)
		return false
	}
	if rep.is_error {
		fmt.eprintfln("ibus: RequestName error %s: %s", rep.error_name, rep.error_text)
		return false
	}
	r := dbus.reader_make(rep.message.body)
	code := dbus.r_u32(&r)
	if !r.ok || code == 0 {
		fmt.eprintfln("ibus: RequestName denied (ok=%v code=%d)", r.ok, code)
		return false
	}
	return true
}

// register_factory exports the Factory and Service interfaces at FACTORY_PATH.
@(require_results)
register_factory :: proc(svc: ^Service) -> bool {
	if err := dbus.register_object(
		svc.conn,
		FACTORY_PATH,
		FACTORY_IFACE,
		handle_factory_method,
		svc,
		factory_methods[:],
	); err != nil {
		fmt.eprintfln("ibus: register Factory failed: %v", err)
		return false
	}
	if err := dbus.register_object(
		svc.conn,
		FACTORY_PATH,
		SERVICE_IFACE,
		handle_factory_service_method,
		svc,
		service_methods[:],
	); err != nil {
		_ = dbus.unregister_object(svc.conn, FACTORY_PATH, FACTORY_IFACE)
		fmt.eprintfln("ibus: register Factory Service failed: %v", err)
		return false
	}
	return true
}

@(private)
handle_factory_method :: proc(user: rawptr, conn: ^dbus.Connection, msg: ^dbus.Message) -> bool {
	svc := cast(^Service)user
	path := dbus.msg_str(msg.path)
	iface := dbus.msg_str(msg.interface)
	member := dbus.msg_str(msg.member)
	if member != "CreateEngine" {
		fmt.eprintfln("ibus: %s %s.%s", path, iface, member)
		return false
	}
	r := dbus.reader_make(msg.body)
	name := dbus.r_string(&r)
	if !r.ok {
		fmt.eprintfln("ibus: %s %s.%s (invalid args)", path, iface, member)
		if err := dbus.send_error_reply(conn, msg, dbus.ERR_INVALID_ARGS, "invalid CreateEngine args"); err != nil {
			fmt.eprintfln("ibus: error reply failed: %v", err)
		}
		return true
	}
	engine_path, ok := create_engine(svc, name)
	if !ok {
		fmt.eprintfln("ibus: %s %s.%s name=%s (failed)", path, iface, member, name)
		if err := dbus.send_error_reply(conn, msg, dbus.ERR_FAILED, "failed to create engine"); err != nil {
			fmt.eprintfln("ibus: error reply failed: %v", err)
		}
		return true
	}
	fmt.eprintfln("ibus: %s %s.%s name=%s -> %s", path, iface, member, name, engine_path)
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	dbus.w_object_path(&w, engine_path)
	if err := dbus.reply_to(conn, msg, "o", dbus.writer_bytes(&w)); err != nil {
		fmt.eprintfln("ibus: CreateEngine reply failed: %v", err)
	}
	return true
}

@(private)
handle_factory_service_method :: proc(user: rawptr, conn: ^dbus.Connection, msg: ^dbus.Message) -> bool {
	svc := cast(^Service)user
	path := dbus.msg_str(msg.path)
	iface := dbus.msg_str(msg.interface)
	member := dbus.msg_str(msg.member)
	fmt.eprintfln("ibus: %s %s.%s", path, iface, member)
	if member != "Destroy" {
		return false
	}
	if err := dbus.reply_to(conn, msg, "", nil); err != nil {
		fmt.eprintfln("ibus: Factory.Destroy reply failed: %v", err)
	}
	svc.running = false
	return true
}

@(private)
create_engine :: proc(svc: ^Service, name: string) -> (path: string, ok: bool) {
	svc.next_engine_id += 1
	engine_path := fmt.aprintf("%s%d", ENGINE_PATH_PREFIX, svc.next_engine_id, allocator = svc.allocator)
	engine_name, nerr := strings.clone(name, svc.allocator)
	if nerr != nil {
		delete(engine_path, svc.allocator)
		return "", false
	}
	layout := layout_for_engine(name)
	sess := session.session_create(svc.blob, svc.picks, session_options_for(svc.cfg, layout), svc.allocator)
	if sess == nil {
		delete(engine_path, svc.allocator)
		delete(engine_name, svc.allocator)
		return "", false
	}
	eng, eerr := new(Engine, svc.allocator)
	if eerr != .None || eng == nil {
		session.session_destroy(sess, svc.allocator)
		delete(engine_path, svc.allocator)
		delete(engine_name, svc.allocator)
		return "", false
	}
	eng^ = Engine{
		path    = engine_path,
		name    = engine_name,
		layout  = layout,
		session = sess,
	}
	if rerr := dbus.register_object(
		svc.conn,
		engine_path,
		ENGINE_IFACE,
		handle_engine_method,
		svc,
		engine_methods[:],
	); rerr != nil {
		free_engine(svc, eng)
		return "", false
	}
	if rerr := dbus.register_object(
		svc.conn,
		engine_path,
		SERVICE_IFACE,
		handle_engine_service_method,
		svc,
		service_methods[:],
	); rerr != nil {
		_ = dbus.unregister_object(svc.conn, engine_path, ENGINE_IFACE)
		free_engine(svc, eng)
		return "", false
	}
	_, aerr := append(&svc.engines, eng)
	if aerr != .None {
		_ = dbus.unregister_object(svc.conn, engine_path, ENGINE_IFACE)
		_ = dbus.unregister_object(svc.conn, engine_path, SERVICE_IFACE)
		free_engine(svc, eng)
		return "", false
	}
	return engine_path, true
}

@(private)
free_engine :: proc(svc: ^Service, eng: ^Engine) {
	session.session_destroy(eng.session, svc.allocator)
	delete(eng.path, svc.allocator)
	delete(eng.name, svc.allocator)
	free(eng, svc.allocator)
}

@(private)
destroy_engine :: proc(svc: ^Service, conn: ^dbus.Connection, path: string) {
	idx := find_engine_index(svc, path)
	if idx < 0 {
		return
	}
	eng := svc.engines[idx]
	_ = dbus.unregister_object(conn, eng.path, ENGINE_IFACE)
	_ = dbus.unregister_object(conn, eng.path, SERVICE_IFACE)
	free_engine(svc, eng)
	ordered_remove(&svc.engines, idx)
}

@(private)
find_engine_index :: proc(svc: ^Service, path: string) -> int {
	for eng, i in svc.engines {
		if eng.path == path {
			return i
		}
	}
	return -1
}
