#+build linux

// Epoll event loop over Wayland, config inotify watcher, picks timerfd, and signalfd.
package kwin

import "core:fmt"
import "core:mem"
import "core:sys/linux"
import "lekha:sys"
import "onaz:platform/linux/wayland"

@(private)
TAG_WAYLAND :: u64(1)
@(private)
TAG_WATCHER :: u64(2)
@(private)
TAG_TIMER :: u64(3)
@(private)
TAG_SIGNAL :: u64(4)
@(private)
PICKS_FLUSH_INTERVAL_SEC :: uint(5)
@(private)
SIGNALFD_INFO_SIZE :: 128

// Loop owns the epoll instance, timers, signal fd, and optional config watcher.
Loop :: struct {
	epoll_fd:    linux.Fd,
	timer_fd:    linux.Fd,
	signal_fd:   linux.Fd,
	watcher:     sys.Watcher,
	has_watcher: bool,
	old_sigmask: linux.Sig_Set,
	sigmask_set: bool,
}

// loop_open creates epoll and registers Wayland, signalfd, timerfd, and optional watcher fds.
@(require_results)
loop_open :: proc(s: ^State, config_dir: string) -> (l: Loop, ok: bool) {
	l.epoll_fd = linux.Fd(-1)
	l.timer_fd = linux.Fd(-1)
	l.signal_fd = linux.Fd(-1)

	ep, eerr := linux.epoll_create1({.FDCLOEXEC})
	if eerr != .NONE {
		fmt.eprintfln("kwin: epoll_create1 failed: %v", eerr)
		return l, false
	}
	l.epoll_fd = ep
	defer if !ok {
		loop_close(&l)
	}

	if !epoll_add(l.epoll_fd, s.conn.fd, {.IN}, TAG_WAYLAND) {
		fmt.eprintln("kwin: failed to register Wayland fd with epoll")
		return l, false
	}

	sfd, old_mask, sok := open_signalfd()
	if !sok {
		return l, false
	}
	l.signal_fd = sfd
	l.old_sigmask = old_mask
	l.sigmask_set = true
	if !epoll_add(l.epoll_fd, l.signal_fd, {.IN}, TAG_SIGNAL) {
		fmt.eprintln("kwin: failed to register signalfd with epoll")
		return l, false
	}

	tfd, tok := open_picks_timerfd()
	if !tok {
		return l, false
	}
	l.timer_fd = tfd
	if !epoll_add(l.epoll_fd, l.timer_fd, {.IN}, TAG_TIMER) {
		fmt.eprintln("kwin: failed to register timerfd with epoll")
		return l, false
	}

	if len(config_dir) > 0 {
		w, wok := sys.watch_open(config_dir, "config.toml")
		if wok {
			l.watcher = w
			l.has_watcher = true
			if !epoll_add(l.epoll_fd, sys.watch_fd(l.watcher), {.IN}, TAG_WATCHER) {
				fmt.eprintln("kwin: failed to register config watcher with epoll")
				sys.watch_close(&l.watcher)
				l.has_watcher = false
			}
		} else {
			fmt.eprintfln("kwin: config watch unavailable for %s", config_dir)
		}
	}
	return l, true
}

// loop_close releases all loop file descriptors and restores the previous signal mask.
loop_close :: proc(l: ^Loop) {
	if l.has_watcher {
		sys.watch_close(&l.watcher)
		l.has_watcher = false
	}
	if int(l.timer_fd) >= 0 {
		_ = linux.close(l.timer_fd)
	}
	if int(l.signal_fd) >= 0 {
		_ = linux.close(l.signal_fd)
	}
	if l.sigmask_set {
		_ = linux.rt_sigprocmask(.SIG_SETMASK, &l.old_sigmask, nil)
	}
	if int(l.epoll_fd) >= 0 {
		_ = linux.close(l.epoll_fd)
	}
	l^ = Loop{
		epoll_fd  = linux.Fd(-1),
		timer_fd  = linux.Fd(-1),
		signal_fd = linux.Fd(-1),
	}
}

// loop_run flushes Wayland and blocks on epoll until a signal or disconnect stops the backend.
loop_run :: proc(l: ^Loop, s: ^State) -> int {
	events: [8]linux.EPoll_Event
	s.running = true
	for s.running {
		free_all(context.temp_allocator)
		if err := wayland.flush(&s.conn); err != nil {
			if err == wayland.Wayland_Error.Connection_Lost {
				return 0
			}
			fmt.eprintfln("kwin: wayland flush failed: %v", err)
			return 1
		}
		n, err := linux.epoll_wait(l.epoll_fd, raw_data(events[:]), i32(len(events)), -1)
		if err == .EINTR {
			continue
		}
		if err != .NONE {
			fmt.eprintfln("kwin: epoll_wait failed: %v", err)
			return 1
		}
		for i in 0 ..< int(n) {
			ev := events[i]
			switch ev.data.u64 {
			case TAG_WAYLAND:
				rc := dispatch_wayland(s, ev.events)
				if rc >= 0 {
					return rc
				}
			case TAG_WATCHER:
				if sys.watch_drain(&l.watcher) {
					reload_config(s)
				}
			case TAG_TIMER:
				drain_timerfd(l.timer_fd)
				flush_picks_if_dirty(s)
			case TAG_SIGNAL:
				drain_signalfd(l.signal_fd)
				s.running = false
			}
		}
	}
	return 0
}

@(private)
dispatch_wayland :: proc(s: ^State, ev_set: linux.EPoll_Event_Set) -> int {
	if .IN in ev_set {
		_, rerr := wayland.read_events(&s.conn)
		if rerr != nil {
			if rerr == wayland.Wayland_Error.Connection_Lost {
				return 0
			}
			fmt.eprintfln("kwin: wayland read failed: %v", rerr)
			return 1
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
					fmt.eprintfln("kwin: wayland event error: %v", err)
				}
				return 1
			}
			if !ok {
				break
			}
			if !route_event(s, &ev) {
				return 1
			}
		}
	}
	if (.HUP in ev_set || .ERR in ev_set) && !(.IN in ev_set) {
		return 0
	}
	return -1
}

@(private)
route_event :: proc(s: ^State, ev: ^wayland.Event) -> bool {
	if ev.object == s.input_method_id && s.input_method_id != 0 {
		return handle_input_method_event(s, ev)
	}
	if ev.object == s.ctx_id && s.ctx_id != 0 {
		return handle_context_event(s, ev)
	}
	if ev.object == s.keyboard_id && s.keyboard_id != 0 {
		return handle_keyboard_event(s, ev)
	}
	if panel_handle_event(s, ev) {
		return true
	}
	return true
}

@(private)
epoll_add :: proc(epfd, fd: linux.Fd, events: linux.EPoll_Event_Set, tag: u64) -> bool {
	ev := linux.EPoll_Event{
		events = events,
		data   = linux.EPoll_Data{u64 = tag},
	}
	return linux.epoll_ctl(epfd, .ADD, fd, &ev) == .NONE
}

@(private)
open_picks_timerfd :: proc() -> (fd: linux.Fd, ok: bool) {
	tfd, cerr := linux.timerfd_create(.MONOTONIC, {.NONBLOCK, .CLOEXEC})
	if cerr != .NONE {
		fmt.eprintfln("kwin: timerfd_create failed: %v", cerr)
		return linux.Fd(-1), false
	}
	spec := linux.ITimer_Spec{
		interval = linux.Time_Spec{time_sec = PICKS_FLUSH_INTERVAL_SEC},
		value    = linux.Time_Spec{time_sec = PICKS_FLUSH_INTERVAL_SEC},
	}
	if serr := linux.timerfd_settime(tfd, {}, &spec, nil); serr != .NONE {
		fmt.eprintfln("kwin: timerfd_settime failed: %v", serr)
		_ = linux.close(tfd)
		return linux.Fd(-1), false
	}
	return tfd, true
}

@(private)
open_signalfd :: proc() -> (fd: linux.Fd, old_mask: linux.Sig_Set, ok: bool) {
	mask: linux.Sig_Set
	sig_set_add(&mask, .SIGINT)
	sig_set_add(&mask, .SIGTERM)
	if merr := linux.rt_sigprocmask(.SIG_BLOCK, &mask, &old_mask); merr != .NONE {
		fmt.eprintfln("kwin: rt_sigprocmask failed: %v", merr)
		return linux.Fd(-1), {}, false
	}
	flags := transmute(u32)linux.Open_Flags{.NONBLOCK, .CLOEXEC}
	ret := linux.syscall(linux.SYS_signalfd4, i32(-1), &mask, uint(size_of(linux.Sig_Set)), flags)
	if ret < 0 {
		_ = linux.rt_sigprocmask(.SIG_SETMASK, &old_mask, nil)
		fmt.eprintfln("kwin: signalfd4 failed: %v", linux.Errno(-ret))
		return linux.Fd(-1), {}, false
	}
	return linux.Fd(ret), old_mask, true
}

@(private)
sig_set_add :: proc(set: ^linux.Sig_Set, sig: linux.Signal) {
	idx := uint(sig) - 1
	bits := uint(size_of(uint) * 8)
	word := idx / bits
	if word < len(set^) {
		set^[word] |= uint(1) << (idx % bits)
	}
}

@(private)
drain_timerfd :: proc(fd: linux.Fd) {
	exp: u64
	buf := mem.ptr_to_bytes(&exp)
	for {
		_, err := linux.read(fd, buf)
		if err == .EINTR {
			continue
		}
		return
	}
}

@(private)
drain_signalfd :: proc(fd: linux.Fd) {
	buf: [SIGNALFD_INFO_SIZE]byte
	for {
		_, err := linux.read(fd, buf[:])
		if err == .EINTR {
			continue
		}
		return
	}
}
