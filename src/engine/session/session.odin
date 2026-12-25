// Composing session state machine for Avro and Probhat layouts.
package session

import "lekha:engine/dict"
import "lekha:engine/fixed"
import "lekha:engine/search"
import "lekha:store"

@(private)
COMMIT_BUF_BYTES :: 2048

Layout :: enum u8 {
	Avro,
	Probhat,
}

Mod :: enum u8 {
	Shift,
	Ctrl,
	Alt,
	Super,
	AltGr,
}

Mods :: bit_set[Mod; u8]

Key :: struct {
	keysym:  u32,
	mods:    Mods,
	pressed: bool,
}

Options :: struct {
	layout:         Layout,
	max_candidates: int,
	show_english:   bool,
	autocorrect:    bool,
	remember_picks: bool,
}

Output :: struct {
	handled:  bool,
	commit:   string,
	preedit:  string,
	cands:    []string,
	selected: int,
	pass_key: bool,
}

Session :: struct {
	blob:       ^dict.Blob,
	picks:      ^store.Picks,
	suggester:  ^search.Suggester,
	opts:       Options,
	typed:      [search.MAX_INPUT_BYTES]byte,
	typed_len:  int,
	commit_buf: [COMMIT_BUF_BYTES]byte,
	commit_len: int,
	cands:      []string,
	selected:   int,
	composing:  bool,
}

// Allocates a Session and its internal Suggester using allocator.
@(require_results)
session_create :: proc(b: ^dict.Blob, picks: ^store.Picks, opts: Options, allocator := context.allocator) -> ^Session {
	s, s_err := new(Session, allocator)
	if s_err != .None || s == nil {
		return nil
	}
	sug := search.suggester_create(b, allocator)
	if sug == nil {
		free(s, allocator)
		return nil
	}
	s.blob = b
	s.picks = picks
	s.suggester = sug
	s.opts = opts
	return s
}

// Releases a Session and its internal Suggester.
session_destroy :: proc(s: ^Session, allocator := context.allocator) {
	if s == nil {
		return
	}
	search.suggester_destroy(s.suggester, allocator)
	free(s, allocator)
}

// Updates session options; switching from Avro to Probhat clears composing state.
session_set_options :: proc(s: ^Session, opts: Options) {
	if s == nil {
		return
	}
	if s.opts.layout == .Avro && opts.layout == .Probhat {
		session_reset(s)
	}
	s.opts = opts
}

// Processes one key event without allocating; returned slices stay valid until the next call.
session_key :: proc(s: ^Session, k: Key) -> Output {
	if s == nil || !k.pressed {
		return Output{handled = false}
	}

	if is_modifier_key(k.keysym) {
		return Output{handled = false}
	}

	if k.mods & {.Ctrl, .Alt, .Super} != {} {
		if s.composing {
			return commit_current(s, true)
		}
		return Output{handled = false}
	}

	if s.opts.layout == .Probhat {
		if s.blob == nil {
			return Output{handled = false}
		}
		text, ok := fixed.probhat_lookup(s.blob.probhat, k.keysym, .AltGr in k.mods)
		if ok {
			return Output{handled = true, commit = text}
		}
		return Output{handled = false}
	}

	if is_composing_char(k.keysym) {
		if s.typed_len < search.MAX_INPUT_BYTES {
			s.typed[s.typed_len] = byte(k.keysym)
			s.typed_len += 1
			return recompute(s)
		}
		return current_output(s)
	}

	if !s.composing {
		return Output{handled = false}
	}

	switch k.keysym {
	case KEY_BACKSPACE:
		s.typed_len -= 1
		if s.typed_len <= 0 {
			session_reset(s)
			return Output{handled = true}
		}
		return recompute(s)
	case KEY_ESCAPE:
		session_reset(s)
		return Output{handled = true}
	}

	return handle_navigation(s, k.keysym)
}

// Commits the highlighted candidate if composing; otherwise returns unhandled.
session_focus_out :: proc(s: ^Session) -> Output {
	if s == nil || !s.composing {
		return Output{handled = false}
	}
	return commit_current(s, false)
}

// Drops composing state without committing.
session_reset :: proc(s: ^Session) {
	if s == nil {
		return
	}
	s.typed_len = 0
	s.cands = nil
	s.selected = 0
	s.composing = false
}

@(private)
recompute :: proc(s: ^Session) -> Output {
	typed := string(s.typed[:s.typed_len])
	pick := ""
	if s.opts.remember_picks && s.picks != nil {
		if val, ok := store.picks_get(s.picks, typed); ok {
			pick = val
		}
	}
	s_opts := search.Options{
		max_candidates = s.opts.max_candidates,
		show_english   = s.opts.show_english,
		autocorrect    = s.opts.autocorrect,
	}
	s.cands = search.suggest(s.suggester, typed, pick, s_opts)
	s.selected = 0
	s.composing = true
	return current_output(s)
}

@(private)
current_output :: proc(s: ^Session) -> Output {
	preedit := ""
	if s.selected >= 0 && s.selected < len(s.cands) {
		preedit = s.cands[s.selected]
	}
	return Output{
		handled  = true,
		preedit  = preedit,
		cands    = s.cands,
		selected = s.selected,
	}
}

@(private)
commit_current :: proc(s: ^Session, pass_key: bool) -> Output {
	text := ""
	if s.selected >= 0 && s.selected < len(s.cands) {
		text = s.cands[s.selected]
	}
	if s.opts.remember_picks && s.picks != nil && s.selected != 0 {
		typed := string(s.typed[:s.typed_len])
		_ = store.picks_put(s.picks, typed, text)
	}
	n := min(len(text), len(s.commit_buf))
	copy(s.commit_buf[:n], text[:n])
	s.commit_len = n
	committed := string(s.commit_buf[:n])
	session_reset(s)
	return Output{
		handled  = true,
		commit   = committed,
		pass_key = pass_key,
	}
}
