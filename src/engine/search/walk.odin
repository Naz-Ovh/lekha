package search

import "lekha:engine/dict"

@(private)
MAX_PIECE_DEPTH :: MAX_SEGMENTS * 2 + 1

@(private)
State :: struct {
	node:   dict.Node,
	parent: i32,
	piece:  string,
}

// Fixed-capacity dictionary walk buffer reused across suggestions with zero allocations.
Walker :: struct {
	states:      [MAX_STATES]State,
	state_count: int,
	word_states: [MAX_WORDS]i32,
	word_count:  int,
	truncated:   bool,
}

@(private)
walker_push :: proc(w: ^Walker, s: State) -> bool {
	if w.state_count >= MAX_STATES {
		w.truncated = true
		return false
	}
	w.states[w.state_count] = s
	w.state_count += 1
	return true
}

@(private)
walker_expand_segment :: proc(
	w: ^Walker,
	b: ^dict.Blob,
	seg: Segment,
	is_first: bool,
	front_start: ^int,
	front_end: ^int,
) {
	old_start := front_start^
	old_end := front_end^
	new_start := w.state_count
	val_count := dict.str_map_val_count(b.patterns, seg.key)

	for vi in 0 ..< val_count {
		alt := dict.str_map_val(b.patterns, seg.key, vi)
		for pi in old_start ..< old_end {
			next_node, ok := dict.trie_walk(b.words, w.states[pi].node, alt)
			if !ok {
				continue
			}
			if !walker_push(w, State{node = next_node, parent = i32(pi), piece = alt}) {
				break
			}
		}
		if w.truncated {
			break
		}
	}

	optional := (dict.str_map_flags(b.patterns, seg.key) & 1) != 0 && !is_first
	if optional {
		front_start^ = old_start
	} else {
		front_start^ = new_start
	}
	front_end^ = w.state_count
}

@(private)
walker_expand_common_suffixes :: proc(
	w: ^Walker,
	b: ^dict.Blob,
	front_start: int,
	front_end: ^int,
) {
	if w.truncated {
		return
	}
	base_end := front_end^
	suffix_count := dict.str_map_len(b.common_suffixes)
	for pi in front_start ..< base_end {
		base_node := w.states[pi].node
		for ci in 0 ..< suffix_count {
			suf := dict.str_map_key(b.common_suffixes, ci)
			next_node, ok := dict.trie_walk(b.words, base_node, suf)
			if !ok {
				continue
			}
			if !walker_push(w, State{node = next_node, parent = i32(pi), piece = suf}) {
				break
			}
		}
		if w.truncated {
			break
		}
	}
	front_end^ = w.state_count
}

@(private)
walker_collect_words :: proc(w: ^Walker, words: dict.Trie, front_start, front_end: int) {
	for idx in front_start ..< front_end {
		node := w.states[idx].node
		if !dict.trie_is_word(words, node) {
			continue
		}
		dup := false
		for j in 0 ..< w.word_count {
			if w.states[w.word_states[j]].node == node {
				dup = true
				break
			}
		}
		if dup {
			continue
		}
		if w.word_count >= MAX_WORDS {
			break
		}
		w.word_states[w.word_count] = i32(idx)
		w.word_count += 1
	}
}

// Walks the dictionary trie for raw roman input using upodesh's pattern segmentation.
walker_run :: proc(w: ^Walker, b: ^dict.Blob, input: string) -> (word_count: int, truncated: bool) {
	if w == nil || b == nil {
		return 0, false
	}
	w.state_count = 0
	w.word_count = 0
	w.truncated = false

	fixed_buf: [MAX_INPUT_BYTES]byte
	fixed_len, fixed_ok := fix_string(input, fixed_buf[:])
	if !fixed_ok || fixed_len == 0 {
		return 0, false
	}

	segs: [MAX_SEGMENTS]Segment
	seg_count, complete := segment(b.patterns, string(fixed_buf[:fixed_len]), segs[:])
	if !complete || seg_count == 0 {
		return 0, false
	}

	w.states[0] = State{node = dict.ROOT, parent = -1, piece = ""}
	w.state_count = 1
	front_start := 0
	front_end := 1

	for si in 0 ..< seg_count {
		walker_expand_segment(w, b, segs[si], si == 0, &front_start, &front_end)
		walker_expand_common_suffixes(w, b, front_start, &front_end)
		if front_start >= front_end || w.truncated {
			break
		}
	}

	walker_collect_words(w, b.words, front_start, front_end)
	return w.word_count, w.truncated
}

// Reconstructs candidate word i into out by following parent links without allocating.
walker_word :: proc(w: ^Walker, i: int, out: []byte) -> (n: int, ok: bool) {
	if w == nil || i < 0 || i >= w.word_count {
		return 0, false
	}
	pieces: [MAX_PIECE_DEPTH]string
	depth := 0
	cur := w.word_states[i]
	for cur >= 0 {
		if int(cur) >= w.state_count {
			return 0, false
		}
		st := w.states[cur]
		if len(st.piece) > 0 {
			if depth >= len(pieces) {
				return 0, false
			}
			pieces[depth] = st.piece
			depth += 1
		}
		cur = st.parent
	}

	written := 0
	for k := depth - 1; k >= 0; k -= 1 {
		piece := pieces[k]
		if written + len(piece) > len(out) {
			return 0, false
		}
		copy(out[written:], piece)
		written += len(piece)
	}
	return written, true
}
