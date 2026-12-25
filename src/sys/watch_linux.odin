#+build linux
package sys

import "core:mem"
import "core:sys/linux"

@(private)
WATCH_NAME_MAX :: 255

@(private)
WATCH_EVENTS :: linux.Inotify_Event_Mask{.CREATE, .MODIFY, .MOVED_TO, .DELETE}

// Watches a directory for changes to one file name.
Watcher :: struct {
	fd:       linux.Fd,
	wd:       linux.Wd,
	name:     [WATCH_NAME_MAX + 1]u8,
	name_len: int,
	valid:    bool,
}

// Opens a non-blocking inotify watcher on dir for file_name events.
watch_open :: proc(dir: string, file_name: string) -> (w: Watcher, ok: bool) {
	if len(dir) == 0 || len(dir) >= 4096 || len(file_name) == 0 || len(file_name) > WATCH_NAME_MAX {
		return {}, false
	}

	fd, ierr := linux.inotify_init1({.NONBLOCK, .CLOEXEC})
	if ierr != .NONE {
		return {}, false
	}

	path_buf: [4096]u8
	copy(path_buf[:], dir)
	path_buf[len(dir)] = 0
	cstr := cstring(raw_data(path_buf[:]))

	wd, werr := linux.inotify_add_watch(fd, cstr, WATCH_EVENTS)
	if werr != .NONE {
		linux.close(fd)
		return {}, false
	}

	w.fd = fd
	w.wd = wd
	copy(w.name[:], file_name)
	w.name_len = len(file_name)
	w.valid = true
	return w, true
}

// Returns the watcher's file descriptor for epoll registration.
watch_fd :: proc(w: Watcher) -> linux.Fd {
	if !w.valid {
		return linux.Fd(-1)
	}
	return w.fd
}

// Drains pending events without blocking; true if file_name was affected.
watch_drain :: proc(w: ^Watcher) -> (changed: bool) {
	if w == nil || !w.valid {
		return false
	}

	buf: [4096]u32
	bytes := mem.slice_to_bytes(buf[:])
	header_size := size_of(linux.Inotify_Event)

	for {
		n, rerr := linux.read(w.fd, bytes)
		if rerr == .EINTR {
			continue
		}
		if rerr == .EAGAIN || rerr == .EWOULDBLOCK {
			return changed
		}
		if rerr != .NONE || n <= 0 {
			return changed
		}
		if n > len(bytes) {
			n = len(bytes)
		}

		off := 0
		for off + header_size <= n {
			// bytes is a u32-aligned stack buffer, inotify pads each record so
			// off stays 4-byte aligned, and off + header_size <= n is bounded above.
			ev := cast(^linux.Inotify_Event)&bytes[off]
			name_bytes_len := int(ev.len)
			if name_bytes_len > n - off - header_size {
				break
			}
			record_len := header_size + name_bytes_len

			if ev.wd == w.wd && (ev.mask & WATCH_EVENTS) != {} {
				name_bytes := bytes[off + header_size : off + record_len]
				event_name_len := 0
				for event_name_len < len(name_bytes) && name_bytes[event_name_len] != 0 {
					event_name_len += 1
				}
				if event_name_len == w.name_len && string(name_bytes[:event_name_len]) == string(w.name[:w.name_len]) {
					changed = true
				}
			}
			off += record_len
		}
	}
}

// Closes the watcher's inotify descriptor.
watch_close :: proc(w: ^Watcher) {
	if w == nil || !w.valid {
		return
	}
	linux.close(w.fd)
	w^ = {}
}
