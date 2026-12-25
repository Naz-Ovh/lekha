#+build linux

// IBus Engine D-Bus handler with spike fake candidates.
package ibus

import "core:fmt"
import "core:unicode/utf8"
import "onaz:platform/linux/dbus"

ENGINE_IFACE :: "org.freedesktop.IBus.Engine"

@(private)
IBUS_RELEASE_MASK :: u32(1 << 30)
@(private)
IBUS_PREEDIT_COMMIT :: u32(1)
@(private)
SIGNAL_TIMEOUT_MS :: i32(1000)

@(private)
KEY_SPACE :: u32(0x20)
@(private)
KEY_ESCAPE :: u32(0xff1b)
@(private)
KEY_LEFT :: u32(0xff51)
@(private)
KEY_UP :: u32(0xff52)
@(private)
KEY_RIGHT :: u32(0xff53)
@(private)
KEY_DOWN :: u32(0xff54)

@(private)
fake_cands := [3]string{"লেখা", "লেখক", "লেখো"}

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

// Engine tracks one exported IBus engine object and its popup state.
Engine :: struct {
	path:         string,
	name:         string,
	popup_active: bool,
	cursor:       int,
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
	switch member {
	case "ProcessKeyEvent":
		return process_key_event(svc, idx, conn, msg)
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
	     "FocusOut",
	     "FocusOutId",
	     "Reset",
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
process_key_event :: proc(svc: ^Service, idx: int, conn: ^dbus.Connection, msg: ^dbus.Message) -> bool {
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
	handled := apply_key_event(&svc.engines[idx], conn, keyval, state)
	fmt.eprintfln("ibus: %s %s.ProcessKeyEvent keyval=0x%x keycode=%d state=0x%x -> %v", path, iface, keyval, keycode, state, handled)
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	dbus.w_bool(&w, handled)
	if err := dbus.reply_to(conn, msg, "b", dbus.writer_bytes(&w)); err != nil {
		fmt.eprintfln("ibus: ProcessKeyEvent reply failed: %v", err)
	}
	return true
}

@(private)
apply_key_event :: proc(eng: ^Engine, conn: ^dbus.Connection, keyval, state: u32) -> bool {
	if (state & IBUS_RELEASE_MASK) != 0 {
		return false
	}
	if is_ascii_letter(keyval) {
		eng.popup_active = true
		eng.cursor = 0
		emit_preedit(conn, eng.path, fake_cands[0], true)
		emit_lookup_table(conn, eng.path, fake_cands[:], eng.cursor)
		return true
	}
	if !eng.popup_active {
		return false
	}
	n := len(fake_cands)
	switch keyval {
	case KEY_LEFT, KEY_UP:
		eng.cursor = (eng.cursor + n - 1) % n
		emit_preedit(conn, eng.path, fake_cands[eng.cursor], true)
		emit_lookup_table(conn, eng.path, fake_cands[:], eng.cursor)
		return true
	case KEY_RIGHT, KEY_DOWN:
		eng.cursor = (eng.cursor + 1) % n
		emit_preedit(conn, eng.path, fake_cands[eng.cursor], true)
		emit_lookup_table(conn, eng.path, fake_cands[:], eng.cursor)
		return true
	case KEY_SPACE:
		emit_commit(conn, eng.path, fake_cands[eng.cursor])
		emit_hide_lookup_table(conn, eng.path)
		emit_clear_preedit(conn, eng.path)
		eng.popup_active = false
		eng.cursor = 0
		return false
	case KEY_ESCAPE:
		emit_hide_lookup_table(conn, eng.path)
		emit_clear_preedit(conn, eng.path)
		eng.popup_active = false
		eng.cursor = 0
		return true
	case:
		return false
	}
}

@(private)
is_ascii_letter :: proc(keyval: u32) -> bool {
	return (keyval >= 'a' && keyval <= 'z') || (keyval >= 'A' && keyval <= 'Z')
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
	emit_engine_signal(conn, path, "HidePreeditText", "", nil)
	emit_preedit(conn, path, "", false)
}

@(private)
emit_lookup_table :: proc(conn: ^dbus.Connection, path: string, cands: []string, cursor: int) {
	w := dbus.writer_make(context.allocator)
	defer delete(w.buf)
	put_lookup_table(&w, cands, cursor, len(cands), false)
	dbus.w_bool(&w, true)
	emit_engine_signal(conn, path, "UpdateLookupTable", "vb", dbus.writer_bytes(&w))
}

@(private)
emit_hide_lookup_table :: proc(conn: ^dbus.Connection, path: string) {
	emit_engine_signal(conn, path, "HideLookupTable", "", nil)
}
