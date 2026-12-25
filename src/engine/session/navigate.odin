// Candidate navigation and commit key handling while composing.
package session

ENTER_PASSES :: false

// Dispatches arrows and commit keys when composing.
@(private)
handle_navigation :: proc(s: ^Session, keysym: u32) -> Output {
	switch keysym {
	case KEY_LEFT, KEY_UP:
		return move_selection(s, -1)
	case KEY_RIGHT, KEY_DOWN:
		return move_selection(s, 1)
	case KEY_SPACE:
		return commit_current(s, true)
	case KEY_RETURN, KEY_KP_ENTER:
		return commit_current(s, ENTER_PASSES)
	}
	// Any other non-composing key commits the highlighted candidate and passes through.
	return commit_current(s, true)
}

@(private)
move_selection :: proc(s: ^Session, delta: int) -> Output {
	n := len(s.cands)
	if n == 0 {
		return Output{handled = true}
	}
	s.selected = (s.selected + delta + n) % n
	return Output{
		handled  = true,
		preedit  = s.cands[s.selected],
		cands    = s.cands,
		selected = s.selected,
	}
}
