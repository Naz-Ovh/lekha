#+build linux

// Epoll event loop over the IBus D-Bus fd, config watcher, picks timerfd, and signalfd.
package ibus

import "core:fmt"
import "core:sys/linux"
import "lekha:sys"
import "onaz:platform/linux/dbus"

@(private)
PICKS_FLUSH_SECONDS :: 5
@(private)
MAX_EPOLL_EVENTS :: 8

@(private)
Loop_Source :: enum u64 {
	Bus    = 1,
	Watch  = 2,
	Timer  = 3,
	Signal = 4,
}

@(private)
sigset_add :: proc(set: ^linux.Sig_Set, sig: linux.Signal) {
	bit := uint(sig) - 1
	bits_per_word := uint(size_of(uint) * 8)
	idx := bit / bits_per_word
	if idx < len(set^) {
		set[idx] |= uint(1) << (bit % bits_per_word)
	}
}

@(private)
open_signalfd :: proc(mask: ^linux.Sig_Set) -> (linux.Fd, linux.Errno) {
	// SFD_NONBLOCK and SFD_CLOEXEC share the exact values of O_NONBLOCK and O_CLOEXEC on Linux.
	flags := transmute(u32)linux.Open_Flags{.NONBLOCK, .CLOEXEC}
	ret := linux.syscall(linux.SYS_signalfd4, i32(-1), mask, size_of(linux.Sig_Set), flags)
	if ret < 0 {
		return linux.Fd(-1), linux.Errno(-ret)
	}
	return linux.Fd(ret), .NONE
}

@(private)
open_picks_timer :: proc() -> (linux.Fd, linux.Errno) {
	tfd, cerr := linux.timerfd_create(.MONOTONIC, {.NONBLOCK, .CLOEXEC})
	if cerr != .NONE {
		return linux.Fd(-1), cerr
	}
	spec := linux.ITimer_Spec{
		interval = {time_sec = PICKS_FLUSH_SECONDS, time_nsec = 0},
		value    = {time_sec = PICKS_FLUSH_SECONDS, time_nsec = 0},
	}
	if serr := linux.timerfd_settime(tfd, {}, &spec, nil); serr != .NONE {
		linux.close(tfd)
		return linux.Fd(-1), serr
	}
	return tfd, .NONE
}

@(private)
epoll_add :: proc(epfd, fd: linux.Fd, source: Loop_Source) -> linux.Errno {
	ev := linux.EPoll_Event{
		events = {.IN},
		data   = {u64 = u64(source)},
	}
	return linux.epoll_ctl(epfd, .ADD, fd, &ev)
}

@(private)
drain_timerfd :: proc(tfd: linux.Fd) {
	buf: [8]u8
	for {
		n, err := linux.read(tfd, buf[:])
		if err == .EINTR {
			continue
		}
		if err != .NONE || n <= 0 {
			return
		}
	}
}

@(private)
drain_signalfd :: proc(sfd: linux.Fd) {
	buf: [128]u8
	for {
		n, err := linux.read(sfd, buf[:])
		if err == .EINTR {
			continue
		}
		if err != .NONE || n <= 0 {
			return
		}
	}
}

@(private)
handle_bus_event :: proc(svc: ^Service, events: linux.EPoll_Event_Set) -> (done: bool, code: int) {
	_, derr := dbus.poll_dispatch(svc.conn)
	if derr != nil {
		if derr == dbus.Dbus_Error.Connection_Lost {
			save_dirty_picks(svc)
			return true, 0
		}
		fmt.eprintfln("ibus: dispatch failed: %v", derr)
		save_dirty_picks(svc)
		return true, 1
	}
	if (.HUP in events || .ERR in events) && !(.IN in events) {
		save_dirty_picks(svc)
		return true, 0
	}
	return false, 0
}

// run_event_loop blocks in epoll until signal, bus close, Factory.Destroy, or error.
run_event_loop :: proc(svc: ^Service) -> int {
	epfd, eerr := linux.epoll_create1({.FDCLOEXEC})
	if eerr != .NONE {
		fmt.eprintfln("ibus: epoll_create1 failed: %v", eerr)
		return 1
	}
	defer linux.close(epfd)

	if err := epoll_add(epfd, dbus.fd(svc.conn), .Bus); err != .NONE {
		fmt.eprintfln("ibus: epoll_ctl bus failed: %v", err)
		return 1
	}

	watcher: sys.Watcher
	if len(svc.config_dir_path) > 0 {
		w, wok := sys.watch_open(svc.config_dir_path, "config.toml")
		if wok {
			watcher = w
			if err := epoll_add(epfd, sys.watch_fd(watcher), .Watch); err != .NONE {
				fmt.eprintfln("ibus: epoll_ctl watcher failed: %v", err)
				sys.watch_close(&watcher)
			}
		}
	}
	defer sys.watch_close(&watcher)

	tfd, terr := open_picks_timer()
	if terr != .NONE {
		fmt.eprintfln("ibus: timerfd setup failed: %v", terr)
		return 1
	}
	defer linux.close(tfd)
	if err := epoll_add(epfd, tfd, .Timer); err != .NONE {
		fmt.eprintfln("ibus: epoll_ctl timer failed: %v", err)
		return 1
	}

	mask: linux.Sig_Set
	sigset_add(&mask, .SIGTERM)
	sigset_add(&mask, .SIGINT)
	old_mask: linux.Sig_Set
	if merr := linux.rt_sigprocmask(.SIG_BLOCK, &mask, &old_mask); merr != .NONE {
		fmt.eprintfln("ibus: rt_sigprocmask failed: %v", merr)
		return 1
	}
	defer _ = linux.rt_sigprocmask(.SIG_SETMASK, &old_mask, nil)

	sfd, serr := open_signalfd(&mask)
	if serr != .NONE {
		fmt.eprintfln("ibus: signalfd4 failed: %v", serr)
		return 1
	}
	defer linux.close(sfd)
	if err := epoll_add(epfd, sfd, .Signal); err != .NONE {
		fmt.eprintfln("ibus: epoll_ctl signal failed: %v", err)
		return 1
	}

	events: [MAX_EPOLL_EVENTS]linux.EPoll_Event
	for svc.running {
		free_all(context.temp_allocator)
		n, werr := linux.epoll_wait(epfd, raw_data(events[:]), i32(len(events)), -1)
		if werr == .EINTR {
			continue
		}
		if werr != .NONE {
			fmt.eprintfln("ibus: epoll_wait failed: %v", werr)
			save_dirty_picks(svc)
			return 1
		}
		for i in 0 ..< int(n) {
			ev := events[i]
			switch Loop_Source(ev.data.u64) {
			case .Bus:
				if done, code := handle_bus_event(svc, ev.events); done {
					return code
				}
			case .Watch:
				if sys.watch_drain(&watcher) {
					reload_config(svc)
				}
			case .Timer:
				drain_timerfd(tfd)
				save_dirty_picks(svc)
			case .Signal:
				drain_signalfd(sfd)
				save_dirty_picks(svc)
				svc.running = false
				return 0
			}
		}
	}
	save_dirty_picks(svc)
	return 0
}
