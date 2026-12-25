#+build linux

// IBus component registration and Factory D-Bus object.
package ibus

import "base:runtime"
import "core:fmt"
import "core:strings"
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
factory_methods := [1]dbus.Method_Sig{
	{name = "CreateEngine", in_sig = "s", out_sig = "o"},
}

@(private)
service_methods := [1]dbus.Method_Sig{
	{name = "Destroy", in_sig = "", out_sig = ""},
}

// Service owns the live IBus component state and registered engines.
Service :: struct {
	conn:           ^dbus.Connection,
	allocator:      runtime.Allocator,
	engines:        [dynamic]Engine,
	next_engine_id: u64,
	running:        bool,
}

// service_init prepares svc to serve Factory and Engine objects on conn.
service_init :: proc(svc: ^Service, conn: ^dbus.Connection, allocator := context.allocator) {
	svc^ = Service{
		conn      = conn,
		allocator = allocator,
		engines   = make([dynamic]Engine, allocator),
		running   = true,
	}
}

// service_destroy releases all engine records owned by svc.
service_destroy :: proc(svc: ^Service) {
	for eng in svc.engines {
		delete(eng.path, svc.allocator)
		delete(eng.name, svc.allocator)
	}
	delete(svc.engines)
	svc^ = {}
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
	engine_name, err := strings.clone(name, svc.allocator)
	if err != nil {
		delete(engine_path, svc.allocator)
		return "", false
	}
	if rerr := dbus.register_object(
		svc.conn,
		engine_path,
		ENGINE_IFACE,
		handle_engine_method,
		svc,
		engine_methods[:],
	); rerr != nil {
		delete(engine_path, svc.allocator)
		delete(engine_name, svc.allocator)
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
		delete(engine_path, svc.allocator)
		delete(engine_name, svc.allocator)
		return "", false
	}
	append(&svc.engines, Engine{path = engine_path, name = engine_name})
	return engine_path, true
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
	delete(eng.path, svc.allocator)
	delete(eng.name, svc.allocator)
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
