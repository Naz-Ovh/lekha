package session

import "core:mem"
import "core:testing"
import "lekha:engine/dict"
import "lekha:engine/search"
import "lekha:store"

@(private)
default_opts :: proc(layout := Layout.Avro) -> Options {
	return Options{
		layout         = layout,
		max_candidates = 10,
		show_english   = true,
		autocorrect    = true,
		remember_picks = true,
	}
}

@(private)
type_ascii :: proc(s: ^Session, text: string) -> Output {
	out: Output
	for i in 0 ..< len(text) {
		out = session_key(s, Key{keysym = u32(text[i]), pressed = true})
	}
	return out
}

@(test)
test_session_avro_typing_and_punct :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	picks := store.picks_create()
	defer store.picks_destroy(picks)

	s := session_create(&b, picks, default_opts(.Avro))
	defer session_destroy(s)

	out := type_ascii(s, "ami")
	testing.expect(t, out.handled)
	testing.expect_value(t, out.selected, 0)
	testing.expect(t, len(out.cands) >= 1)
	testing.expect_value(t, out.preedit, "আমি")
	testing.expect_value(t, out.cands[0], "আমি")
	testing.expect_value(t, out.commit, "")
	testing.expect(t, !out.pass_key)

	// Every Avro composing punctuation char and digit stays in composition.
	session_reset(s)
	composing := "aZ09.,:^$`"
	for i in 0 ..< len(composing) {
		ch_out := session_key(s, Key{keysym = u32(composing[i]), pressed = true})
		testing.expectf(t, ch_out.handled, "char %q should be handled", composing[i])
		testing.expectf(t, len(ch_out.cands) >= 1, "char %q should produce candidates", composing[i])
		testing.expect_value(t, ch_out.selected, 0)
		testing.expect_value(t, ch_out.preedit, ch_out.cands[0])
	}
}

@(test)
test_session_release_and_shortcut_mods :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	picks := store.picks_create()
	defer store.picks_destroy(picks)

	s := session_create(&b, picks, default_opts(.Avro))
	defer session_destroy(s)

	// Release events are never handled, whether idle or composing.
	rel_idle := session_key(s, Key{keysym = 'a', pressed = false})
	testing.expect(t, !rel_idle.handled)

	_ = type_ascii(s, "ami")
	rel_comp := session_key(s, Key{keysym = 'a', pressed = false})
	testing.expect(t, !rel_comp.handled)
	testing.expect(t, s.composing)

	cases := []struct {
		name: string,
		mods: Mods,
	}{
		{"ctrl", {.Ctrl}},
		{"alt", {.Alt}},
		{"super", {.Super}},
	}

	for tc in cases {
		// Idle with shortcut modifier passes through unhandled.
		session_reset(s)
		idle_out := session_key(s, Key{keysym = 'a', mods = tc.mods, pressed = true})
		testing.expectf(t, !idle_out.handled, "%s idle should be unhandled", tc.name)
		testing.expectf(t, !idle_out.pass_key, "%s idle pass_key should be false", tc.name)

		// Composing with shortcut modifier commits highlighted candidate and passes key.
		_ = type_ascii(s, "ami")
		comp_out := session_key(s, Key{keysym = 'a', mods = tc.mods, pressed = true})
		testing.expectf(t, comp_out.handled, "%s composing should be handled", tc.name)
		testing.expectf(t, comp_out.pass_key, "%s composing should pass_key", tc.name)
		testing.expect_value(t, comp_out.commit, "আমি")
		testing.expect_value(t, comp_out.preedit, "")
		testing.expect(t, comp_out.cands == nil)
		testing.expect(t, !s.composing)
	}
}

@(test)
test_session_max_input_cap :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := session_create(&b, nil, default_opts(.Avro))
	defer session_destroy(s)

	out: Output
	for _ in 0 ..< search.MAX_INPUT_BYTES {
		out = session_key(s, Key{keysym = 'k', pressed = true})
		testing.expect(t, out.handled)
	}
	prev_len := s.typed_len
	testing.expect_value(t, prev_len, search.MAX_INPUT_BYTES)
	prev_preedit := out.preedit

	extra := session_key(s, Key{keysym = 'a', pressed = true})
	testing.expect(t, extra.handled)
	testing.expect_value(t, s.typed_len, search.MAX_INPUT_BYTES)
	testing.expect_value(t, extra.preedit, prev_preedit)
	testing.expect(t, len(extra.cands) >= 1)
}

@(test)
test_session_backspace_and_escape :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := session_create(&b, nil, default_opts(.Avro))
	defer session_destroy(s)

	// Idle Backspace and Escape are unhandled.
	testing.expect(t, !session_key(s, Key{keysym = KEY_BACKSPACE, pressed = true}).handled)
	testing.expect(t, !session_key(s, Key{keysym = KEY_ESCAPE, pressed = true}).handled)

	// Backspace mid-word recomputes and keeps composing.
	_ = type_ascii(s, "ami")
	bs1 := session_key(s, Key{keysym = KEY_BACKSPACE, pressed = true})
	testing.expect(t, bs1.handled)
	testing.expect(t, s.composing)
	testing.expect_value(t, bs1.preedit, "আম")
	testing.expect_value(t, bs1.selected, 0)

	// Backspace to empty ends composing cleanly.
	_ = session_key(s, Key{keysym = KEY_BACKSPACE, pressed = true})
	bs_last := session_key(s, Key{keysym = KEY_BACKSPACE, pressed = true})
	testing.expect(t, bs_last.handled)
	testing.expect(t, !s.composing)
	testing.expect_value(t, bs_last.preedit, "")
	testing.expect(t, bs_last.cands == nil)
	testing.expect_value(t, bs_last.commit, "")

	// Escape while composing resets without committing.
	_ = type_ascii(s, "ami")
	esc := session_key(s, Key{keysym = KEY_ESCAPE, pressed = true})
	testing.expect(t, esc.handled)
	testing.expect(t, !s.composing)
	testing.expect_value(t, esc.preedit, "")
	testing.expect(t, esc.cands == nil)
	testing.expect_value(t, esc.commit, "")
	testing.expect(t, !esc.pass_key)
}

@(test)
test_session_probhat_and_layout_switch :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := session_create(&b, nil, default_opts(.Probhat))
	defer session_destroy(s)

	cases := []struct {
		name:    string,
		keysym:  u32,
		mods:    Mods,
		handled: bool,
		commit:  string,
	}{
		{"digit_0", '0', {}, true, "০"},
		{"lower_a", 'a', {}, true, "া"},
		{"upper_A", 'A', {.Shift}, true, "অ"},
		{"altgr_0", '0', {.AltGr}, true, "৸"},
		{"miss_arrow", KEY_LEFT, {}, false, ""},
		{"ctrl_0_passthrough", '0', {.Ctrl}, false, ""},
	}

	for tc in cases {
		out := session_key(s, Key{keysym = tc.keysym, mods = tc.mods, pressed = true})
		testing.expectf(t, out.handled == tc.handled, "%s handled mismatch", tc.name)
		testing.expectf(t, out.commit == tc.commit, "%s commit expected=%q got=%q", tc.name, tc.commit, out.commit)
		testing.expectf(t, !s.composing, "%s probhat must never compose", tc.name)
		testing.expectf(t, out.preedit == "", "%s probhat preedit must be empty", tc.name)
		testing.expectf(t, out.cands == nil, "%s probhat cands must be nil", tc.name)
	}

	// Switching from Avro to Probhat drops any in-flight composition.
	session_set_options(s, default_opts(.Avro))
	_ = type_ascii(s, "ami")
	testing.expect(t, s.composing)
	session_set_options(s, default_opts(.Probhat))
	testing.expect(t, !s.composing)
	testing.expect_value(t, s.typed_len, 0)
	testing.expect(t, s.cands == nil)
}

@(test)
test_session_focus_out_and_reset :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	picks := store.picks_create()
	defer store.picks_destroy(picks)

	s := session_create(&b, picks, default_opts(.Avro))
	defer session_destroy(s)

	idle := session_focus_out(s)
	testing.expect(t, !idle.handled)
	testing.expect_value(t, idle.commit, "")

	// Focus out commits the highlighted non-zero pick and records it.
	_ = type_ascii(s, "nodir")
	sel := session_key(s, Key{keysym = KEY_RIGHT, pressed = true})
	testing.expect_value(t, sel.selected, 1)
	picked := sel.preedit

	fo := session_focus_out(s)
	testing.expect(t, fo.handled)
	testing.expect_value(t, fo.commit, picked)
	testing.expect(t, !fo.pass_key)
	testing.expect(t, !s.composing)
	stored, ok := store.picks_get(picks, "nodir")
	testing.expect(t, ok)
	testing.expect_value(t, stored, picked)

	// Reset drops composing state without committing.
	_ = type_ascii(s, "ami")
	session_reset(s)
	testing.expect(t, !s.composing)
	testing.expect_value(t, s.typed_len, 0)
	testing.expect(t, s.cands == nil)
	testing.expect_value(t, s.selected, 0)
}

@(test)
test_session_key_zero_alloc :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	picks := store.picks_create()
	defer store.picks_destroy(picks)

	s := session_create(&b, picks, default_opts(.Avro))
	defer session_destroy(s)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)

	prev := context.allocator
	context.allocator = mem.tracking_allocator(&track)

	_ = type_ascii(s, "nodir")
	_ = session_key(s, Key{keysym = 0xffe1, pressed = true})
	_ = session_key(s, Key{keysym = KEY_RIGHT, pressed = true})
	_ = session_key(s, Key{keysym = KEY_BACKSPACE, pressed = true})
	_ = session_key(s, Key{keysym = 'r', pressed = true})
	_ = session_focus_out(s)
	_ = type_ascii(s, "ami")
	_ = session_key(s, Key{keysym = KEY_ESCAPE, pressed = true})
	_ = type_ascii(s, "ami")
	session_reset(s)
	session_set_options(s, default_opts(.Probhat))
	_ = session_key(s, Key{keysym = '0', pressed = true})
	_ = session_key(s, Key{keysym = '0', mods = {.AltGr}, pressed = true})

	context.allocator = prev
	testing.expect_value(t, track.total_allocation_count, 0)
}

@(test)
test_session_modifier_keys_do_not_commit :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := session_create(&b, nil, default_opts(.Avro))
	defer session_destroy(s)

	// Mid-word Shift_L + 'O' keeps composing "bO" without committing "b".
	_ = type_ascii(s, "b")
	sh_l := session_key(s, Key{keysym = 0xffe1, pressed = true})
	testing.expect(t, !sh_l.handled)
	testing.expect_value(t, sh_l.commit, "")
	testing.expect(t, s.composing)
	testing.expect_value(t, string(s.typed[:s.typed_len]), "b")

	out_bo := session_key(s, Key{keysym = 'O', mods = {.Shift}, pressed = true})
	testing.expect(t, out_bo.handled)
	testing.expect_value(t, out_bo.commit, "")
	testing.expect(t, s.composing)
	testing.expect_value(t, string(s.typed[:s.typed_len]), "bO")
	testing.expect_value(t, out_bo.preedit, "বো")

	// Mid-word Shift_R + 'I' keeps composing "amI" without committing "am".
	session_reset(s)
	_ = type_ascii(s, "am")
	sh_r := session_key(s, Key{keysym = 0xffe2, pressed = true})
	testing.expect(t, !sh_r.handled)
	testing.expect(t, s.composing)
	out_ami := session_key(s, Key{keysym = 'I', mods = {.Shift}, pressed = true})
	testing.expect(t, out_ami.handled)
	testing.expect_value(t, string(s.typed[:s.typed_len]), "amI")
	testing.expect_value(t, out_ami.preedit, "আমী")

	// Other standalone modifier and lock keys leave composition intact.
	mods := []u32{0xffe5, 0xfe03, 0xff7f, 0xffe3, 0xffe9, 0xffeb}
	for sym in mods {
		m_out := session_key(s, Key{keysym = sym, pressed = true})
		testing.expectf(t, !m_out.handled, "modifier 0x%x should not be handled", sym)
		testing.expectf(t, m_out.commit == "", "modifier 0x%x must not commit", sym)
		testing.expectf(t, s.composing, "modifier 0x%x must keep composing", sym)
		testing.expect_value(t, string(s.typed[:s.typed_len]), "amI")
	}

	// Ctrl+c (non-modifier key with Ctrl held) still commits and passes through.
	ctrl_c := session_key(s, Key{keysym = 'c', mods = {.Ctrl}, pressed = true})
	testing.expect(t, ctrl_c.handled)
	testing.expect(t, ctrl_c.pass_key)
	testing.expect_value(t, ctrl_c.commit, "আমী")
	testing.expect(t, !s.composing)
}
