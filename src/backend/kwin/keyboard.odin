#+build linux

// Grabbed wl_keyboard event handling and translation into session.Key events.
package kwin

import "core:fmt"
import "core:sys/linux"
import "lekha:engine/session"
import "onaz:platform/linux/wayland"
import "onaz:platform/linux/xkb"

// handle_keyboard_event dispatches wl_keyboard events on the grabbed keyboard object.
handle_keyboard_event :: proc(s: ^State, ev: ^wayland.Event) -> bool {
	switch ev.opcode {
	case WL_KEYBOARD_EVENT_KEYMAP:
		return handle_keymap(s, ev)
	case WL_KEYBOARD_EVENT_ENTER:
		_, e1 := wayland.read_uint(&ev.args)
		_, e2 := wayland.read_object(&ev.args)
		_, e3 := wayland.read_array(&ev.args)
		if e1 != .None || e2 != .None || e3 != .None {
			fmt.eprintln("kwin: malformed wl_keyboard.enter event")
			return false
		}
		return true
	case WL_KEYBOARD_EVENT_LEAVE:
		_, e1 := wayland.read_uint(&ev.args)
		_, e2 := wayland.read_object(&ev.args)
		if e1 != .None || e2 != .None {
			fmt.eprintln("kwin: malformed wl_keyboard.leave event")
			return false
		}
		return true
	case WL_KEYBOARD_EVENT_KEY:
		return handle_key(s, ev)
	case WL_KEYBOARD_EVENT_MODIFIERS:
		return handle_modifiers(s, ev)
	case WL_KEYBOARD_EVENT_REPEAT_INFO:
		_, e1 := wayland.read_int(&ev.args)
		_, e2 := wayland.read_int(&ev.args)
		if e1 != .None || e2 != .None {
			fmt.eprintln("kwin: malformed wl_keyboard.repeat_info event")
			return false
		}
		return true
	case:
		return true
	}
}

@(private)
handle_keymap :: proc(s: ^State, ev: ^wayland.Event) -> bool {
	format, e1 := wayland.read_uint(&ev.args)
	size, e2 := wayland.read_uint(&ev.args)
	if e1 != .None || e2 != .None {
		fmt.eprintln("kwin: malformed wl_keyboard.keymap event")
		return false
	}
	fd, fd_err := wayland.take_fd(&s.conn)
	if fd_err != nil {
		fmt.eprintfln("kwin: missing keymap fd: %v", fd_err)
		return false
	}
	if format != KEYMAP_FORMAT_XKB_V1 {
		_ = linux.close(fd)
		fmt.eprintfln("kwin: ignoring unsupported keymap format %d", format)
		return true
	}
	// xkb.set_keymap_fd takes ownership of fd and closes it on return.
	if err := xkb.set_keymap_fd(&s.xkb, fd, size); err != nil {
		fmt.eprintfln("kwin: failed to load keymap: %v", err)
	}
	return true
}

@(private)
handle_modifiers :: proc(s: ^State, ev: ^wayland.Event) -> bool {
	_, e1 := wayland.read_uint(&ev.args)
	depressed, e2 := wayland.read_uint(&ev.args)
	latched, e3 := wayland.read_uint(&ev.args)
	locked, e4 := wayland.read_uint(&ev.args)
	group, e5 := wayland.read_uint(&ev.args)
	if e1 != .None || e2 != .None || e3 != .None || e4 != .None || e5 != .None {
		fmt.eprintln("kwin: malformed wl_keyboard.modifiers event")
		return false
	}
	s.mods_depressed = depressed
	xkb.update_mods(&s.xkb, depressed, latched, locked, group)
	return true
}

@(private)
handle_key :: proc(s: ^State, ev: ^wayland.Event) -> bool {
	_, e1 := wayland.read_uint(&ev.args)
	time_ms, e2 := wayland.read_uint(&ev.args)
	keycode, e3 := wayland.read_uint(&ev.args)
	key_state, e4 := wayland.read_uint(&ev.args)
	if e1 != .None || e2 != .None || e3 != .None || e4 != .None {
		fmt.eprintln("kwin: malformed wl_keyboard.key event")
		return false
	}
	key_buf: [64]byte
	// Wayland key events carry evdev keycodes; xkb.key applies the +8 XKB offset.
	sym, _ := xkb.key(&s.xkb, keycode, key_buf[:])
	k := session.Key{
		keysym  = sym,
		mods    = map_xkb_mods(xkb.modifiers(&s.xkb)),
		pressed = key_state == KEY_STATE_PRESSED,
	}
	out := session.session_key(s.session, k)
	if out.handled {
		if len(out.commit) > 0 {
			send_commit_string(s, out.commit)
		}
		if len(out.preedit) > 0 || s.has_preedit {
			send_preedit_string(s, out.preedit, out.preedit)
			s.has_preedit = len(out.preedit) > 0
		}
		if len(out.cands) > 0 {
			state_set_cands(s, out.cands, out.selected)
		} else {
			state_clear_cands(s)
		}
	}
	if !out.handled || out.pass_key {
		send_keysym(s, time_ms, sym, key_state)
	}
	return true
}

@(private)
map_xkb_mods :: proc(xm: xkb.Modifiers) -> session.Mods {
	mods: session.Mods
	if .Shift in xm {
		mods += {.Shift}
	}
	if .Ctrl in xm {
		mods += {.Ctrl}
	}
	if .Alt in xm {
		mods += {.Alt}
	}
	if .Super in xm {
		mods += {.Super}
	}
	return mods
}
