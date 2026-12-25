#+build linux

// IBus Engine D-Bus handler wired to lekha:engine/session.
package ibus

import "core:fmt"
import "core:unicode/utf8"
import "lekha:engine/session"
import "onaz:platform/linux/dbus"

ENGINE_IFACE :: "org.freedesktop.IBus.Engine"

IBUS_SHIFT_MASK :: u32(1 << 0)
IBUS_CONTROL_MASK :: u32(1 << 2)
IBUS_MOD1_MASK :: u32(1 << 3)
IBUS_MOD4_MASK :: u32(1 << 6)
IBUS_MOD5_MASK :: u32(1 << 7)
IBUS_SUPER_MASK :: u32(1 << 26)
IBUS_RELEASE_MASK :: u32(1 << 30)

@(private)
IBUS_PREEDIT_COMMIT :: u32(1)
@(private)
SIGNAL_TIMEOUT_MS :: i32(1000)

@(private)
engine_methods := [23]dbus.Method_Sig{
	{name = "ProcessKeyEvent", in_sig = "uuu", out_sig = "b"},
	{name = "SetCursorLocation", in_sig = "iiii", out_sig = ""},
	{name = "ProcessHandWritingEvent", in_sig = "ad", out_sig = ""},
	{name = "CancelHandWriting", in_sig = "u", out_sig = ""},
	{name = "SetCapabilities", in_sig = "u", out_sig = ""},
	{name = "PropertyActivate", in_sig = "su", out_sig = ""},
	{name = "PropertyShow", in_sig = "s", out_sig = ""},
	{name = "PropertyHide", in_sig = "s", out_sig = ""},
	{name = "CandidateClicked", in_sig = "uuu", out_sig = ""},
	{name = "FocusIn", in_sig = "", out_sig = ""},
	{name = "FocusInId", in_sig = "ss", out_sig = ""},
	{name = "FocusOut", in_sig = "", out_sig = ""},
	{name = "FocusOutId", in_sig = "s", out_sig = ""},
	{name = "Reset", in_sig = "", out_sig = ""},
	{name = "Enable", in_sig = "", out_sig = ""},
	{name = "Disable", in_sig = "", out_sig = ""},
	{name = "PageUp", in_sig = "", out_sig = ""},
	{name = "PageDown", in_sig = "", out_sig = ""},
	{name = "CursorUp", in_sig = "", out_sig = ""},
	{name = "CursorDown", in_sig = "", out_sig = ""},
	{name = "SetSurroundingText", in_sig = "vuu", out_sig = ""},
	{name = "PanelExtensionReceived", in_sig = "v", out_sig = ""},
	{name = "PanelExtensionRegisterKeys", in_sig = "v", out_sig = ""},
}

// Engine tracks one exported IBus engine object and its composing session.
Engine :: struct {
	path:    string,
	name:    string,
	layout:  session.Layout,
	session: ^session.Session,
}

// translate_key maps an IBus (keyval, state) pair into a session.Key.
translate_key :: proc(keyval, state: u32) -> session.Key {
	mods: session.Mods
	if (state & IBUS_SHIFT_MASK) != 0 {
		mods += {.Shift}
	}
	if (state & IBUS_CONTROL_MASK) != 0 {
		mods += {.Ctrl}
	}
	if (state & IBUS_MOD1_MASK) != 0 {
		mods += {.Alt}
	}
	if (state & (IBUS_MOD4_MASK | IBUS_SUPER_MASK)) != 0 {
		mods += {.Super}
	}
	if (state & IBUS_MOD5_MASK) != 0 {
		mods += {.AltGr}
	}
	return session.Key{
		keysym  = keyval,
		mods    = mods,
		pressed = (state & IBUS_RELEASE_MASK) == 0,
	}
}

@(private)
handle_engine_method :: proc(user: rawptr, conn: ^dbus.Connection, msg: ^dbus.Message) -> bool {
	svc := cast(^Service)user
	path := dbus.msg_str(msg.path)
	iface := dbus.msg_str(msg.interface)
	member := dbus.msg_str(msg.member)
	idx := find_engine_index(svc, path)
	if idx < 0 {
		fmt.eprintfln("ibus: %s %s.%s (unknown engine)", path, iface, member)
		return false
	}
	eng := svc.engines[idx]
	switch member {
	case "ProcessKeyEvent":
		return process_key_event(svc, eng, conn, msg)
	case "FocusOut":
		return handle_focus_out(svc, eng, conn, msg)
	case "Reset":
		return handle_reset(eng, conn, msg)
	case "SetCursorLocation",
	     "ProcessHandWritingEvent",
	     "CancelHandWriting",
	     "SetCapabilities",
	     "PropertyActivate",
	     "PropertyShow",
	     "PropertyHide",
	     "CandidateClicked",
	     "FocusIn",
	     "FocusInId",
	     "FocusOutId",
	     "Enable",
	     "Disable",
	     "PageUp",
	     "PageDown",
	     "CursorUp",
	     "CursorDown",
	     "SetSurroundingText",
	     "PanelExtensionReceived",
	     "PanelExtensionRegisterKeys":
		fmt.eprintfln("ibus: %s %s.%s", path, iface, member)
		if err := dbus.reply_to(conn, msg, "", nil); err != nil {
			fmt.eprintfln("ibus: %s reply failed: %v", member, err)
		}
		return true
	case:
		fmt.eprintfln("ibus: %s %s.%s (unknown)", path, iface, member)
		return false
	}
}

@(private)
handle_engine_service_method :: proc(user: rawptr, conn: ^dbus.Connection, msg: ^dbus.Message) -> bool {
	svc := cast(^Service)user
	path := dbus.msg_str(msg.path)
	iface := dbus.msg_str(msg.interface)
	member := dbus.msg_str(msg.member)
	fmt.eprintfln("ibus: %s %s.%s", path, iface, member)
	if member != "Destroy" {
		return false
	}
	if err := dbus.reply_to(conn, msg, "", nil); err != nil {
		fmt.eprintfln("ibus: Engine.Destroy reply failed: %v", err)
	}
	destroy_engine(svc, conn, path)
	return true
}

@(private)
process_key_event :: proc(svc: ^Service, eng: ^Engine, conn: ^dbus.Connection, msg: ^dbus.Message) -> bool {
	path := dbus.msg_str(msg.path)
	iface := dbus.msg_str(msg.interface)
	r := dbus.reader_make(msg.body)
	keyval := dbus.r_u32(&r)
	keycode := dbus.r_u32(&r)
	state := dbus.r_u32(&r)
	if !r.ok {
		fmt.eprintfln("ibus: %s %s.ProcessKeyEvent (invalid args)", path, iface)
		if err := dbus.send_error_reply(conn, msg, dbus.ERR_INVALID_ARGS, "invalid ProcessKeyEvent args"); err != nil {
			fmt.eprintfln("ibus: error reply failed: %v", err)
		}
		return true
	}
	out := session.session_key(eng.session, translate_key(keyval, state))
	if out.handled {
		emit_output(conn, eng, out, svc.cfg.orientation == .Vertical)
	}
	reply := out.handled && !out.pass_key
	fmt.eprintfln(
		"ibus: %s %s.ProcessKeyEvent keyval=0x%x keycode=%d state=0x%x -> %v",
		path,
		iface,
		keyval,
		keycode,
		state,
		reply,
	)
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	dbus.w_bool(&w, reply)
	if err := dbus.reply_to(conn, msg, "b", dbus.writer_bytes(&w)); err != nil {
		fmt.eprintfln("ibus: ProcessKeyEvent reply failed: %v", err)
	}
	return true
}

@(private)
handle_focus_out :: proc(svc: ^Service, eng: ^Engine, conn: ^dbus.Connection, msg: ^dbus.Message) -> bool {
	path := dbus.msg_str(msg.path)
	iface := dbus.msg_str(msg.interface)
	fmt.eprintfln("ibus: %s %s.FocusOut", path, iface)
	out := session.session_focus_out(eng.session)
	if out.handled {
		emit_output(conn, eng, out, svc.cfg.orientation == .Vertical)
	}
	if err := dbus.reply_to(conn, msg, "", nil); err != nil {
		fmt.eprintfln("ibus: FocusOut reply failed: %v", err)
	}
	return true
}

@(private)
handle_reset :: proc(eng: ^Engine, conn: ^dbus.Connection, msg: ^dbus.Message) -> bool {
	path := dbus.msg_str(msg.path)
	iface := dbus.msg_str(msg.interface)
	fmt.eprintfln("ibus: %s %s.Reset", path, iface)
	session.session_reset(eng.session)
	emit_clear_preedit(conn, eng.path)
	emit_hide_lookup_table(conn, eng.path)
	if err := dbus.reply_to(conn, msg, "", nil); err != nil {
		fmt.eprintfln("ibus: Reset reply failed: %v", err)
	}
	return true
}

@(private)
emit_output :: proc(conn: ^dbus.Connection, eng: ^Engine, out: session.Output, vertical: bool) {
	if len(out.commit) > 0 {
		emit_commit(conn, eng.path, out.commit)
	}
	if len(out.preedit) > 0 {
		emit_preedit(conn, eng.path, out.preedit, true)
	} else {
		emit_clear_preedit(conn, eng.path)
	}
	if out.cands != nil {
		emit_lookup_table(conn, eng.path, out.cands, out.selected, vertical)
	} else {
		emit_hide_lookup_table(conn, eng.path)
	}
}

@(private)
emit_engine_signal :: proc(conn: ^dbus.Connection, path, member, sig: string, body: []u8) {
	if err := dbus.send_signal(conn, "", path, ENGINE_IFACE, member, sig, body, SIGNAL_TIMEOUT_MS); err != nil {
		fmt.eprintfln("ibus: signal %s on %s failed: %v", member, path, err)
	}
}

@(private)
emit_commit :: proc(conn: ^dbus.Connection, path, text: string) {
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	put_text(&w, text)
	emit_engine_signal(conn, path, "CommitText", "v", dbus.writer_bytes(&w))
}

@(private)
emit_preedit :: proc(conn: ^dbus.Connection, path, text: string, visible: bool) {
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	put_text(&w, text)
	dbus.w_u32(&w, u32(utf8.rune_count_in_string(text)))
	dbus.w_bool(&w, visible)
	dbus.w_u32(&w, IBUS_PREEDIT_COMMIT)
	emit_engine_signal(conn, path, "UpdatePreeditText", "vubu", dbus.writer_bytes(&w))
}

@(private)
emit_clear_preedit :: proc(conn: ^dbus.Connection, path: string) {
	emit_preedit(conn, path, "", false)
	emit_engine_signal(conn, path, "HidePreeditText", "", nil)
}

@(private)
emit_lookup_table :: proc(conn: ^dbus.Connection, path: string, cands: []string, cursor: int, vertical: bool) {
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	put_lookup_table(&w, cands, cursor, len(cands), vertical)
	dbus.w_bool(&w, true)
	emit_engine_signal(conn, path, "UpdateLookupTable", "vb", dbus.writer_bytes(&w))
}

@(private)
emit_hide_lookup_table :: proc(conn: ^dbus.Connection, path: string) {
	emit_engine_signal(conn, path, "HideLookupTable", "", nil)
}
