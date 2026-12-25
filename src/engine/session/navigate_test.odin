package session

import "core:mem"
import "core:testing"
import "lekha:engine/dict"
import "lekha:store"

@(private)
nav_opts :: proc(remember := true) -> Options {
	return Options{
		layout         = .Avro,
		max_candidates = 10,
		show_english   = true,
		autocorrect    = true,
		remember_picks = remember,
	}
}

@(private)
nav_type :: proc(s: ^Session, text: string) -> Output {
	out: Output
	for i in 0 ..< len(text) {
		out = session_key(s, Key{keysym = u32(text[i]), pressed = true})
	}
	return out
}

@(test)
test_navigate_wrap_around :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := session_create(&b, nil, nav_opts(false))
	defer session_destroy(s)

	initial := nav_type(s, "nodir")
	n := len(initial.cands)
	testing.expect(t, n >= 3)
	testing.expect_value(t, initial.selected, 0)

	cases := []struct {
		keysym: u32,
		want:   int,
	}{
		{KEY_LEFT, n - 1},
		{KEY_RIGHT, 0},
		{KEY_UP, n - 1},
		{KEY_DOWN, 0},
		{KEY_RIGHT, 1},
		{KEY_DOWN, 2},
		{KEY_LEFT, 1},
		{KEY_UP, 0},
	}

	for tc in cases {
		out := session_key(s, Key{keysym = tc.keysym, pressed = true})
		testing.expect(t, out.handled)
		testing.expect_value(t, out.selected, tc.want)
		testing.expect_value(t, out.preedit, initial.cands[tc.want])
		testing.expect_value(t, len(out.cands), n)
		testing.expect(t, !out.pass_key)
		testing.expect_value(t, out.commit, "")
		testing.expect(t, s.composing)
	}
}

@(test)
test_navigate_commit_keys :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := session_create(&b, nil, nav_opts(false))
	defer session_destroy(s)

	cases := []struct {
		name:      string,
		keysym:    u32,
		pass_key:  bool,
	}{
		{"space", KEY_SPACE, true},
		{"return", KEY_RETURN, ENTER_PASSES},
		{"kp_enter", KEY_KP_ENTER, ENTER_PASSES},
		{"tab", KEY_TAB, true},
		{"exclaim", '!', true},
		{"question", '?', true},
		{"f1", 0xffbe, true},
	}

	for tc in cases {
		_ = nav_type(s, "ami")
		out := session_key(s, Key{keysym = tc.keysym, pressed = true})
		testing.expectf(t, out.handled, "%s should be handled", tc.name)
		testing.expectf(t, out.commit == "আমি", "%s expected commit আমি got %q", tc.name, out.commit)
		testing.expectf(t, out.pass_key == tc.pass_key, "%s pass_key expected %v got %v", tc.name, tc.pass_key, out.pass_key)
		testing.expectf(t, out.preedit == "", "%s preedit should be cleared", tc.name)
		testing.expectf(t, out.cands == nil, "%s cands should be nil", tc.name)
		testing.expectf(t, !s.composing, "%s should end composing", tc.name)
	}

	testing.expect(t, !ENTER_PASSES)
}

@(test)
test_navigate_remember_picks_rules :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	picks := store.picks_create()
	defer store.picks_destroy(picks)

	s := session_create(&b, picks, nav_opts(true))
	defer session_destroy(s)

	// Committing index 0 must NOT store a pick.
	_ = nav_type(s, "ami")
	c0 := session_key(s, Key{keysym = KEY_SPACE, pressed = true})
	testing.expect_value(t, c0.commit, "আমি")
	_, ok0 := store.picks_get(picks, "ami")
	testing.expect(t, !ok0)

	// Committing selected != 0 MUST store a pick.
	_ = nav_type(s, "nodir")
	sel := session_key(s, Key{keysym = KEY_RIGHT, pressed = true})
	testing.expect_value(t, sel.selected, 1)
	picked := sel.preedit
	c1 := session_key(s, Key{keysym = KEY_RETURN, pressed = true})
	testing.expect_value(t, c1.commit, picked)
	testing.expect(t, !c1.pass_key)

	got, ok1 := store.picks_get(picks, "nodir")
	testing.expect(t, ok1)
	testing.expect_value(t, got, picked)

	// Re-typing nodir lists the remembered pick at index 1.
	again := nav_type(s, "nodir")
	testing.expect(t, len(again.cands) >= 2)
	testing.expect_value(t, again.cands[1], picked)
	session_reset(s)

	// With remember_picks disabled, committing selected != 0 does NOT store.
	session_set_options(s, nav_opts(false))
	_ = nav_type(s, "ami")
	_ = session_key(s, Key{keysym = KEY_RIGHT, pressed = true})
	_ = session_key(s, Key{keysym = KEY_SPACE, pressed = true})
	_, ok2 := store.picks_get(picks, "ami")
	testing.expect(t, !ok2)
}

@(test)
test_navigate_idle_unhandled :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := session_create(&b, nil, nav_opts(false))
	defer session_destroy(s)

	idle_keys := []u32{
		KEY_LEFT,
		KEY_UP,
		KEY_RIGHT,
		KEY_DOWN,
		KEY_SPACE,
		KEY_RETURN,
		KEY_KP_ENTER,
		KEY_TAB,
		KEY_ESCAPE,
		'!',
		'?',
		0xffbe,
	}

	for ks in idle_keys {
		out := session_key(s, Key{keysym = ks, pressed = true})
		testing.expectf(t, !out.handled, "idle keysym 0x%x should be unhandled", ks)
		testing.expect(t, !out.pass_key)
		testing.expect_value(t, out.commit, "")
		testing.expect_value(t, out.preedit, "")
		testing.expect(t, out.cands == nil)
	}
}

@(test)
test_navigate_zero_alloc :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	picks := store.picks_create()
	defer store.picks_destroy(picks)

	s := session_create(&b, picks, nav_opts(true))
	defer session_destroy(s)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)

	prev := context.allocator
	context.allocator = mem.tracking_allocator(&track)

	_ = nav_type(s, "nodir")
	_ = session_key(s, Key{keysym = KEY_LEFT, pressed = true})
	_ = session_key(s, Key{keysym = KEY_RIGHT, pressed = true})
	_ = session_key(s, Key{keysym = KEY_DOWN, pressed = true})
	_ = session_key(s, Key{keysym = KEY_UP, pressed = true})
	_ = session_key(s, Key{keysym = KEY_RIGHT, pressed = true})
	_ = session_key(s, Key{keysym = KEY_SPACE, pressed = true})

	_ = nav_type(s, "nodir")
	_ = session_key(s, Key{keysym = KEY_RIGHT, pressed = true})
	_ = session_key(s, Key{keysym = KEY_RETURN, pressed = true})

	context.allocator = prev
	testing.expect_value(t, track.total_allocation_count, 0)
}
