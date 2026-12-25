#+build linux

// IBus backend entry point and blocking poll loop.
package ibus

import "core:fmt"
import "core:sys/linux"
import "onaz:platform/linux/dbus"

// run connects to IBus, exports Factory/Engine services, and blocks until exit.
run :: proc() -> int {
	defer free_all(context.temp_allocator)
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
	service_init(&svc, &conn, context.allocator)
	defer service_destroy(&svc)

	if !register_factory(&svc) {
		return 1
	}
	fmt.eprintfln("ibus: ready as %s", COMPONENT_NAME)
	return run_event_loop(&svc)
}

@(private)
run_event_loop :: proc(svc: ^Service) -> int {
	fds := [1]linux.Poll_Fd{{fd = dbus.fd(svc.conn), events = {.IN}}}
	for svc.running {
		free_all(context.temp_allocator)
		fds[0].revents = {}
		n, perr := linux.poll(fds[:], -1)
		if perr == .EINTR {
			continue
		}
		if perr != nil {
			fmt.eprintfln("ibus: poll failed: %v", perr)
			return 1
		}
		if n <= 0 {
			continue
		}
		if .NVAL in fds[0].revents {
			fmt.eprintln("ibus: bus fd invalid")
			return 1
		}
		_, derr := dbus.poll_dispatch(svc.conn)
		if derr != nil {
			if derr == dbus.Dbus_Error.Connection_Lost {
				return 0
			}
			fmt.eprintfln("ibus: dispatch failed: %v", derr)
			return 1
		}
		if (.HUP in fds[0].revents || .ERR in fds[0].revents) && !(.IN in fds[0].revents) {
			return 0
		}
	}
	return 0
}
