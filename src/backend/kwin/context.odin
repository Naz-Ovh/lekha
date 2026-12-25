#+build linux

// KWin backend state, input-method-v1 protocol requests, and context events.
package kwin

import "core:fmt"
import "lekha:config"
import "lekha:engine/dict"
import "lekha:engine/search"
import "lekha:engine/session"
import "lekha:store"
import "onaz:platform/linux/wayland"
import "onaz:platform/linux/xkb"

WL_COMPOSITOR_INTERFACE :: "wl_compositor"
WL_SHM_INTERFACE :: "wl_shm"

WL_KEYBOARD_REQUEST_RELEASE :: u16(0)

WL_KEYBOARD_EVENT_KEYMAP :: u16(0)
WL_KEYBOARD_EVENT_ENTER :: u16(1)
WL_KEYBOARD_EVENT_LEAVE :: u16(2)
WL_KEYBOARD_EVENT_KEY :: u16(3)
WL_KEYBOARD_EVENT_MODIFIERS :: u16(4)
WL_KEYBOARD_EVENT_REPEAT_INFO :: u16(5)

KEYMAP_FORMAT_XKB_V1 :: u32(1)
KEY_STATE_PRESSED :: u32(1)
MAX_CANDIDATES :: 10

// State holds the Wayland objects, session, config, picks, and candidate snapshot.
State :: struct {
	conn:            wayland.Connection,
	registry:        u32,
	input_method_id: u32,
	compositor_id:   u32, // saved for F3 panel surface creation
	shm_id:          u32, // saved for F3 shared-memory buffers
	input_panel_id:  u32, // saved for F3 overlay panel role
	ctx_id:          u32,
	keyboard_id:     u32,
	serial:          u32,
	mods_depressed:  u32,
	has_preedit:     bool,
	xkb:             xkb.Keyboard,
	blob:            dict.Blob,
	picks:           ^store.Picks,
	session:         ^session.Session,
	cfg:             config.Config,
	config_path:     string,
	picks_path:      string,
	running:         bool,
	// Candidate snapshot and overlay panel state.
	cand_buf:        [MAX_CANDIDATES][search.MAX_WORD_BYTES]byte,
	cand_lens:       [MAX_CANDIDATES]int,
	cand_views:      [MAX_CANDIDATES]string,
	cand_count:      int,
	cand_selected:   int,
	cands_dirty:     bool,
	panel:           Panel,
}

// state_set_cands copies candidates into the fixed snapshot buffer and updates the panel.
state_set_cands :: proc(s: ^State, cands: []string, selected: int) {
	count := min(len(cands), MAX_CANDIDATES)
	changed := count != s.cand_count || selected != s.cand_selected
	for i in 0 ..< count {
		word := cands[i]
		n := min(len(word), search.MAX_WORD_BYTES)
		if !changed && (n != s.cand_lens[i] || string(s.cand_buf[i][:n]) != word[:n]) {
			changed = true
		}
		copy(s.cand_buf[i][:n], word[:n])
		s.cand_lens[i] = n
		s.cand_views[i] = string(s.cand_buf[i][:n])
	}
	for i in count ..< MAX_CANDIDATES {
		s.cand_lens[i] = 0
		s.cand_views[i] = ""
	}
	s.cand_count = count
	s.cand_selected = selected
	if changed {
		s.cands_dirty = true
	}
	if s.cand_count > 0 {
		panel_update(s)
	} else {
		panel_hide(s)
	}
}

// state_clear_cands empties the retained candidate snapshot and hides the panel.
state_clear_cands :: proc(s: ^State) {
	if s.cand_count == 0 && s.cand_selected == 0 {
		panel_hide(s)
		return
	}
	for i in 0 ..< MAX_CANDIDATES {
		s.cand_lens[i] = 0
		s.cand_views[i] = ""
	}
	s.cand_count = 0
	s.cand_selected = 0
	s.cands_dirty = true
	panel_hide(s)
}

// state_release_context releases the grabbed keyboard and destroys the active context.
state_release_context :: proc(s: ^State) {
	if s.keyboard_id != 0 {
		send_empty_request(s, s.keyboard_id, WL_KEYBOARD_REQUEST_RELEASE, "wl_keyboard.release")
		s.keyboard_id = 0
	}
	if s.ctx_id != 0 {
		send_empty_request(
			s,
			s.ctx_id,
			wayland.ZWP_INPUT_METHOD_CONTEXT_V1_REQUEST_DESTROY,
			"context.destroy",
		)
		s.ctx_id = 0
	}
	s.serial = 0
	s.mods_depressed = 0
	s.has_preedit = false
}

@(private)
send_empty_request :: proc(s: ^State, object: u32, opcode: u16, label: string) {
	if object == 0 {
		return
	}
	m: wayland.Message
	wayland.message_begin(&m, object, opcode)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: %s send failed: %v", label, err)
	}
}

// send_commit_string sends zwp_input_method_context_v1.commit_string(serial, text).
send_commit_string :: proc(s: ^State, text: string) {
	if s.ctx_id == 0 {
		return
	}
	m: wayland.Message
	wayland.message_begin(&m, s.ctx_id, wayland.ZWP_INPUT_METHOD_CONTEXT_V1_REQUEST_COMMIT_STRING)
	wayland.put_uint(&m, s.serial)
	wayland.put_string(&m, text)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: commit_string send failed: %v", err)
	}
}

// send_preedit_string sends zwp_input_method_context_v1.preedit_string(serial, text, commit).
send_preedit_string :: proc(s: ^State, text, commit: string) {
	if s.ctx_id == 0 {
		return
	}
	m: wayland.Message
	wayland.message_begin(&m, s.ctx_id, wayland.ZWP_INPUT_METHOD_CONTEXT_V1_REQUEST_PREEDIT_STRING)
	wayland.put_uint(&m, s.serial)
	wayland.put_string(&m, text)
	wayland.put_string(&m, commit)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: preedit_string send failed: %v", err)
	}
}

// send_keysym sends zwp_input_method_context_v1.keysym(serial, time, sym, state, modifiers).
send_keysym :: proc(s: ^State, time_ms, sym, key_state: u32) {
	if s.ctx_id == 0 {
		return
	}
	m: wayland.Message
	wayland.message_begin(&m, s.ctx_id, wayland.ZWP_INPUT_METHOD_CONTEXT_V1_REQUEST_KEYSYM)
	wayland.put_uint(&m, s.serial)
	wayland.put_uint(&m, time_ms)
	wayland.put_uint(&m, sym)
	wayland.put_uint(&m, key_state)
	wayland.put_uint(&m, s.mods_depressed)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: keysym send failed: %v", err)
	}
}

// send_grab_keyboard sends zwp_input_method_context_v1.grab_keyboard(keyboard).
@(require_results)
send_grab_keyboard :: proc(s: ^State) -> bool {
	if s.ctx_id == 0 {
		return false
	}
	kbd_id, id_err := wayland.new_id(&s.conn)
	if id_err != nil {
		fmt.eprintfln("kwin: new_id for wl_keyboard failed: %v", id_err)
		return false
	}
	m: wayland.Message
	wayland.message_begin(&m, s.ctx_id, wayland.ZWP_INPUT_METHOD_CONTEXT_V1_REQUEST_GRAB_KEYBOARD)
	wayland.put_new_id(&m, kbd_id)
	if err := wayland.send(&s.conn, &m); err != nil {
		fmt.eprintfln("kwin: grab_keyboard send failed: %v", err)
		return false
	}
	s.keyboard_id = kbd_id
	return true
}

// handle_input_method_event dispatches zwp_input_method_v1 activate and deactivate events.
handle_input_method_event :: proc(s: ^State, ev: ^wayland.Event) -> bool {
	switch ev.opcode {
	case wayland.ZWP_INPUT_METHOD_V1_EVENT_ACTIVATE:
		new_ctx_id, err := wayland.read_new_id(&ev.args)
		if err != .None {
			fmt.eprintfln("kwin: malformed activate event: %v", err)
			return false
		}
		if s.ctx_id != 0 {
			state_release_context(s)
		}
		s.ctx_id = new_ctx_id
		s.serial = 0
		s.has_preedit = false
		session.session_reset(s.session)
		state_clear_cands(s)
		if !send_grab_keyboard(s) {
			return false
		}
		return true
	case wayland.ZWP_INPUT_METHOD_V1_EVENT_DEACTIVATE:
		deact_id, err := wayland.read_object(&ev.args)
		if err != .None {
			fmt.eprintfln("kwin: malformed deactivate event: %v", err)
			return false
		}
		if deact_id != s.ctx_id || s.ctx_id == 0 {
			return true
		}
		out := session.session_focus_out(s.session)
		if len(out.commit) > 0 {
			send_commit_string(s, out.commit)
		}
		if s.has_preedit {
			send_preedit_string(s, "", "")
			s.has_preedit = false
		}
		session.session_reset(s.session)
		state_clear_cands(s)
		state_release_context(s)
		return true
	case:
		return true
	}
}

// handle_context_event dispatches zwp_input_method_context_v1 events.
handle_context_event :: proc(s: ^State, ev: ^wayland.Event) -> bool {
	switch ev.opcode {
	case wayland.ZWP_INPUT_METHOD_CONTEXT_V1_EVENT_SURROUNDING_TEXT:
		_, e1 := wayland.read_string(&ev.args)
		_, e2 := wayland.read_uint(&ev.args)
		_, e3 := wayland.read_uint(&ev.args)
		if e1 != .None || e2 != .None || e3 != .None {
			fmt.eprintln("kwin: malformed surrounding_text event")
			return false
		}
		return true
	case wayland.ZWP_INPUT_METHOD_CONTEXT_V1_EVENT_RESET:
		if s.has_preedit {
			send_preedit_string(s, "", "")
			s.has_preedit = false
		}
		session.session_reset(s.session)
		state_clear_cands(s)
		return true
	case wayland.ZWP_INPUT_METHOD_CONTEXT_V1_EVENT_CONTENT_TYPE:
		_, e1 := wayland.read_uint(&ev.args)
		_, e2 := wayland.read_uint(&ev.args)
		if e1 != .None || e2 != .None {
			fmt.eprintln("kwin: malformed content_type event")
			return false
		}
		return true
	case wayland.ZWP_INPUT_METHOD_CONTEXT_V1_EVENT_INVOKE_ACTION:
		_, e1 := wayland.read_uint(&ev.args)
		_, e2 := wayland.read_uint(&ev.args)
		if e1 != .None || e2 != .None {
			fmt.eprintln("kwin: malformed invoke_action event")
			return false
		}
		return true
	case wayland.ZWP_INPUT_METHOD_CONTEXT_V1_EVENT_COMMIT_STATE:
		serial, err := wayland.read_uint(&ev.args)
		if err != .None {
			fmt.eprintfln("kwin: malformed commit_state event: %v", err)
			return false
		}
		s.serial = serial
		return true
	case wayland.ZWP_INPUT_METHOD_CONTEXT_V1_EVENT_PREFERRED_LANGUAGE:
		_, err := wayland.read_string(&ev.args)
		if err != .None {
			fmt.eprintln("kwin: malformed preferred_language event")
			return false
		}
		return true
	case:
		return true
	}
}
