#+build linux

// Double-buffered wl_shm pool helper for the KWin candidate panel.
package kwin

import "core:fmt"
import "core:sync"
import "core:sys/linux"
import "onaz:platform/linux/wayland"

WL_SHM_REQUEST_CREATE_POOL :: u16(0)
WL_SHM_POOL_REQUEST_CREATE_BUFFER :: u16(0)
WL_SHM_POOL_REQUEST_DESTROY :: u16(1)
WL_BUFFER_REQUEST_DESTROY :: u16(0)
WL_BUFFER_EVENT_RELEASE :: u16(0)
WL_SHM_FORMAT_ARGB8888 :: u32(0)

SHM_SLOT_COUNT :: 2
// Caps single-buffer pixel count so w * h * 4 * 2 fits safely in i32 and i64.
SHM_MAX_PIXELS :: i64(268435455)

@(private)
shm_tmp_counter: u64

// Shm_Pool owns a double-buffered ARGB8888 wl_shm mapping and its Wayland objects.
Shm_Pool :: struct {
	pool_id:    u32,
	buffer_ids: [SHM_SLOT_COUNT]u32,
	busy:       [SHM_SLOT_COUNT]bool,
	fd:         linux.Fd,
	fd_open:    bool,
	base:       rawptr,
	map_bytes:  uint,
	width:      i32,
	height:     i32,
	slot_bytes: i64,
}

// shm_create allocates and maps a two-slot ARGB8888 wl_shm pool.
@(require_results)
shm_create :: proc(conn: ^wayland.Connection, shm_id: u32, p: ^Shm_Pool, width, height: i32) -> bool {
	if conn == nil || !conn.open || shm_id == 0 || width <= 0 || height <= 0 {
		return false
	}
	pixel_count := i64(width) * i64(height)
	if pixel_count <= 0 || pixel_count > SHM_MAX_PIXELS {
		return false
	}
	slot_bytes := pixel_count * 4
	total_bytes := slot_bytes * SHM_SLOT_COUNT
	if total_bytes <= 0 || total_bytes > i64(max(i32)) {
		return false
	}

	fd, fd_ok := open_shm_fd(total_bytes)
	if !fd_ok {
		return false
	}
	p.fd = fd
	p.fd_open = true

	ok := false
	defer if !ok {
		shm_destroy(conn, p)
	}

	base, mmap_err := linux.mmap(0, uint(total_bytes), {.READ, .WRITE}, {.SHARED}, fd, 0)
	if mmap_err != .NONE {
		fmt.eprintfln("kwin: shm mmap failed: %v", mmap_err)
		return false
	}
	p.base = base
	p.map_bytes = uint(total_bytes)
	p.width = width
	p.height = height
	p.slot_bytes = slot_bytes

	pool_id, id_err := wayland.new_id(conn)
	if id_err != nil {
		fmt.eprintfln("kwin: new_id for wl_shm_pool failed: %v", id_err)
		return false
	}
	p.pool_id = pool_id

	dup_fd, dup_err := linux.dup(fd)
	if dup_err != .NONE {
		fmt.eprintfln("kwin: shm dup failed: %v", dup_err)
		return false
	}
	m: wayland.Message
	wayland.message_begin(&m, shm_id, WL_SHM_REQUEST_CREATE_POOL)
	wayland.put_new_id(&m, pool_id)
	if !wayland.put_fd(&m, i32(dup_fd)) {
		_ = linux.close(dup_fd)
		return false
	}
	wayland.put_int(&m, i32(total_bytes))
	if err := wayland.send(conn, &m); err != nil {
		fmt.eprintfln("kwin: wl_shm.create_pool failed: %v", err)
		return false
	}

	stride := width * 4
	for i in 0 ..< SHM_SLOT_COUNT {
		buf_id, berr := wayland.new_id(conn)
		if berr != nil {
			fmt.eprintfln("kwin: new_id for wl_buffer failed: %v", berr)
			return false
		}
		p.buffer_ids[i] = buf_id
		offset := i32(slot_bytes * i64(i))
		wayland.message_begin(&m, p.pool_id, WL_SHM_POOL_REQUEST_CREATE_BUFFER)
		wayland.put_new_id(&m, buf_id)
		wayland.put_int(&m, offset)
		wayland.put_int(&m, width)
		wayland.put_int(&m, height)
		wayland.put_int(&m, stride)
		wayland.put_uint(&m, WL_SHM_FORMAT_ARGB8888)
		if err := wayland.send(conn, &m); err != nil {
			fmt.eprintfln("kwin: wl_shm_pool.create_buffer failed: %v", err)
			return false
		}
	}

	ok = true
	return true
}

// shm_resize reuses the pool if dimensions match, or recreates it otherwise.
@(require_results)
shm_resize :: proc(conn: ^wayland.Connection, shm_id: u32, p: ^Shm_Pool, width, height: i32) -> bool {
	if p.pool_id != 0 && p.base != nil && p.width == width && p.height == height {
		return true
	}
	shm_destroy(conn, p)
	return shm_create(conn, shm_id, p, width, height)
}

// shm_destroy destroys buffers and pool objects, unmaps memory, and closes the fd.
shm_destroy :: proc(conn: ^wayland.Connection, p: ^Shm_Pool) {
	if conn != nil && conn.open {
		for buf_id in p.buffer_ids {
			if buf_id != 0 {
				m: wayland.Message
				wayland.message_begin(&m, buf_id, WL_BUFFER_REQUEST_DESTROY)
				if err := wayland.send(conn, &m); err != nil {
					fmt.eprintfln("kwin: wl_buffer.destroy failed: %v", err)
				}
			}
		}
		if p.pool_id != 0 {
			m: wayland.Message
			wayland.message_begin(&m, p.pool_id, WL_SHM_POOL_REQUEST_DESTROY)
			if err := wayland.send(conn, &m); err != nil {
				fmt.eprintfln("kwin: wl_shm_pool.destroy failed: %v", err)
			}
		}
	}
	if p.base != nil {
		_ = linux.munmap(p.base, p.map_bytes)
	}
	if p.fd_open {
		_ = linux.close(p.fd)
	}
	p^ = {}
}

// shm_acquire_slot returns the first idle slot and its ARGB8888 pixel slice.
@(require_results)
shm_acquire_slot :: proc(p: ^Shm_Pool) -> (slot: int, pixels: []u32, ok: bool) {
	if p.base == nil || p.width <= 0 || p.height <= 0 {
		return -1, nil, false
	}
	count := int(i64(p.width) * i64(p.height))
	// Bounds: shm_create mapped exactly count * SHM_SLOT_COUNT u32 pixels.
	all := ([^]u32)(p.base)[:count * SHM_SLOT_COUNT]
	for i in 0 ..< SHM_SLOT_COUNT {
		if !p.busy[i] {
			return i, all[i * count:][:count], true
		}
	}
	return -1, nil, false
}

// shm_mark_busy marks a slot as in-flight until wl_buffer.release arrives.
shm_mark_busy :: proc(p: ^Shm_Pool, slot: int) {
	if slot >= 0 && slot < SHM_SLOT_COUNT {
		p.busy[slot] = true
	}
}

// shm_handle_event clears slot busy state on wl_buffer.release events.
shm_handle_event :: proc(p: ^Shm_Pool, ev: ^wayland.Event) -> (matched: bool, released: bool) {
	if ev.object == 0 {
		return false, false
	}
	for buf_id, i in p.buffer_ids {
		if buf_id == ev.object {
			if ev.opcode == WL_BUFFER_EVENT_RELEASE {
				p.busy[i] = false
				return true, true
			}
			return true, false
		}
	}
	return false, false
}

@(private, require_results)
open_shm_fd :: proc(size: i64) -> (fd: linux.Fd, ok: bool) {
	mfd, merr := linux.memfd_create("lekha-panel", {.CLOEXEC})
	if merr == .NONE {
		if linux.ftruncate(mfd, size) == .NONE {
			return mfd, true
		}
		_ = linux.close(mfd)
	}
	return open_tmp_shm_fd(size)
}

@(private, require_results)
open_tmp_shm_fd :: proc(size: i64) -> (fd: linux.Fd, ok: bool) {
	// Relaxed ordering suffices: counter only needs unique values across threads.
	seq := sync.atomic_add_explicit(&shm_tmp_counter, 1, .Relaxed)
	pid := linux.getpid()
	path_buf: [64]byte
	path := fmt.bprintf(path_buf[:len(path_buf) - 1], "/tmp/lekha-panel-%d-%d", pid, seq)
	path_buf[len(path)] = 0
	cpath := cstring(raw_data(path_buf[:]))

	tfd, oerr := linux.open(cpath, {.RDWR, .CREAT, .EXCL, .CLOEXEC}, {.IRUSR, .IWUSR})
	if oerr != .NONE {
		fmt.eprintfln("kwin: tmp shm open failed: %v", oerr)
		return linux.Fd(-1), false
	}
	_ = linux.unlink(cpath)
	if terr := linux.ftruncate(tfd, size); terr != .NONE {
		fmt.eprintfln("kwin: tmp shm ftruncate failed: %v", terr)
		_ = linux.close(tfd)
		return linux.Fd(-1), false
	}
	return tfd, true
}
