#+build linux

// IBus bus address discovery and connection over onaz:platform/linux/dbus.
package ibus

import "core:os"
import "core:strings"
import "core:sys/linux"
import "lekha:sys"
import "onaz:platform/linux/dbus"

@(private)
ADDRESS_KEY :: "IBUS_ADDRESS="
@(private)
DAEMON_PID_KEY :: "IBUS_DAEMON_PID="
@(private)
ADDRESS_FILE_MAX :: 8192

// address_from_file returns the IBUS_ADDRESS value sliced from text; pure.
address_from_file :: proc(text: string) -> (addr: string, ok: bool) {
	i := 0
	for i < len(text) {
		j := i
		for j < len(text) && text[j] != '\n' {
			j += 1
		}
		line := text[i:j]
		if len(line) > 0 && line[len(line) - 1] == '\r' {
			line = line[:len(line) - 1]
		}
		i = j + 1
		if len(line) == 0 || line[0] == '#' {
			continue
		}
		if strings.has_prefix(line, ADDRESS_KEY) {
			value := line[len(ADDRESS_KEY):]
			addr = value
			ok = len(value) > 0
		}
	}
	return
}

// bus_address returns the IBus daemon address from the env or socket file.
bus_address :: proc(allocator := context.allocator) -> (addr: string, ok: bool) {
	env_addr, found := os.lookup_env("IBUS_ADDRESS", allocator)
	if found && len(env_addr) > 0 {
		return env_addr, true
	}
	if found {
		delete(env_addr, allocator)
	}

	path, pok := ibus_socket_path(allocator)
	if !pok {
		return "", false
	}
	defer delete(path, allocator)

	data, rerr := sys.read_file(path, ADDRESS_FILE_MAX, allocator)
	if rerr != nil {
		return "", false
	}
	defer delete(data, allocator)

	text := string(data)
	if !daemon_alive(text) {
		return "", false
	}
	value, vok := address_from_file(text)
	if !vok {
		return "", false
	}
	return strings.clone(value, allocator), true
}

// bus_connect opens, authenticates and says Hello on the IBus daemon bus.
bus_connect :: proc() -> (c: dbus.Connection, ok: bool) {
	addr, aok := bus_address(context.allocator)
	if !aok {
		return {}, false
	}
	defer delete(addr, context.allocator)

	if dbus.connect_to(&c, addr) != nil {
		return {}, false
	}
	if dbus.auth_and_hello(&c, 5000) != nil {
		dbus.close(&c)
		return {}, false
	}
	// Drop routed queue state so no slice in c points into its own pool.
	c.queue = {}
	c.pending = {}
	c.q_head = 0
	c.q_count = 0
	c.p_head = 0
	c.p_count = 0
	return c, true
}

@(private)
ibus_socket_path :: proc(allocator := context.allocator) -> (path: string, ok: bool) {
	override, found := os.lookup_env("IBUS_ADDRESS_FILE", allocator)
	if found && len(override) > 0 {
		return override, true
	}
	if found {
		delete(override, allocator)
	}

	config, cok := config_home(allocator)
	if !cok {
		return "", false
	}
	defer delete(config, allocator)

	machine, mok := machine_id(allocator)
	if !mok {
		return "", false
	}
	defer delete(machine, allocator)

	hostname, displaynumber := display_parts(allocator)
	defer delete(hostname, allocator)
	defer delete(displaynumber, allocator)

	name := strings.concatenate({machine, "-", hostname, "-", displaynumber}, allocator)
	defer delete(name, allocator)
	path = strings.concatenate({config, "/ibus/bus/", name}, allocator)
	if len(path) == 0 {
		return "", false
	}
	return path, true
}

@(private)
config_home :: proc(allocator := context.allocator) -> (string, bool) {
	base, found := os.lookup_env("XDG_CONFIG_HOME", allocator)
	if found && len(base) > 0 {
		return base, true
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
	defer delete(home, allocator)

	path := strings.concatenate({home, "/.config"}, allocator)
	if len(path) == 0 {
		return "", false
	}
	return path, true
}

@(private)
machine_id :: proc(allocator := context.allocator) -> (string, bool) {
	paths := [2]string{"/var/lib/dbus/machine-id", "/etc/machine-id"}
	for path in paths {
		data, err := sys.read_file(path, 256, allocator)
		if err != nil {
			continue
		}
		id := strings.clone(strings.trim_space(string(data)), allocator)
		delete(data, allocator)
		if len(id) > 0 {
			return id, true
		}
		delete(id, allocator)
	}
	return strings.clone("machine-id", allocator), true
}

@(private)
display_parts :: proc(allocator := context.allocator) -> (hostname, displaynumber: string) {
	display, found := os.lookup_env("WAYLAND_DISPLAY", allocator)
	if found && len(display) > 0 {
		defer delete(display, allocator)
		return strings.clone("unix", allocator), strings.clone(display, allocator)
	}
	if found {
		delete(display, allocator)
	}

	display, found = os.lookup_env("DISPLAY", allocator)
	if !found || len(display) == 0 {
		if found {
			delete(display, allocator)
		}
		return strings.clone("unix", allocator), strings.clone("0", allocator)
	}
	defer delete(display, allocator)

	host_part := display
	number_part := "0"
	if colon := strings.index_byte(display, ':'); colon >= 0 {
		host_part = display[:colon]
		rest := display[colon + 1:]
		if dot := strings.index_byte(rest, '.'); dot >= 0 {
			number_part = rest[:dot]
		} else {
			number_part = rest
		}
	}
	if len(host_part) == 0 {
		host_part = "unix"
	}
	return strings.clone(host_part, allocator), strings.clone(number_part, allocator)
}

@(private)
daemon_alive :: proc(text: string) -> bool {
	pid: i64 = -1
	present := false
	i := 0
	for i < len(text) {
		j := i
		for j < len(text) && text[j] != '\n' {
			j += 1
		}
		line := text[i:j]
		if len(line) > 0 && line[len(line) - 1] == '\r' {
			line = line[:len(line) - 1]
		}
		i = j + 1
		if len(line) == 0 || line[0] == '#' {
			continue
		}
		if strings.has_prefix(line, DAEMON_PID_KEY) {
			present = true
			raw := line[len(DAEMON_PID_KEY):]
			value: i64 = 0
			digits := 0
			for ch in raw {
				if ch < '0' || ch > '9' {
					break
				}
				if value > (max(i64) - 9) / 10 {
					value = -1
					break
				}
				value = value * 10 + i64(ch - '0')
				digits += 1
			}
			pid = value if digits > 0 else -1
		}
	}
	if !present {
		return true
	}
	if pid <= 0 || pid > i64(max(i32)) {
		return false
	}
	return linux.kill(linux.Pid(pid), linux.Signal(0)) == nil
}
