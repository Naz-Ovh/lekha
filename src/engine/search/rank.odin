package search

@(private)
MAX_DISTANCE_RUNES :: 64

@(private)
Ranked_Word :: struct {
	text: string,
	dist: int,
}

@(private)
decode_capped_runes :: proc(s: string, out: []rune) -> int {
	count := 0
	for r in s {
		if count >= len(out) {
			break
		}
		out[count] = r
		count += 1
	}
	return count
}

// Computes rune-level Levenshtein edit distance on pre-decoded slices, trimming shared ends.
@(private)
edit_distance_runes :: proc(a, b: []rune) -> int {
	a_s := a
	b_s := b
	for len(a_s) > 0 && len(b_s) > 0 && a_s[0] == b_s[0] {
		a_s = a_s[1:]
		b_s = b_s[1:]
	}
	for len(a_s) > 0 && len(b_s) > 0 && a_s[len(a_s) - 1] == b_s[len(b_s) - 1] {
		a_s = a_s[:len(a_s) - 1]
		b_s = b_s[:len(b_s) - 1]
	}

	na := len(a_s)
	nb := len(b_s)
	if na == 0 {
		return nb
	}
	if nb == 0 {
		return na
	}

	// Keep the DP row sized to the shorter sequence.
	short_s := a_s
	long_s := b_s
	if nb < na {
		short_s = b_s
		long_s = a_s
	}

	prev: [MAX_DISTANCE_RUNES + 1]int
	curr: [MAX_DISTANCE_RUNES + 1]int
	for j := 0; j <= len(short_s); j += 1 {
		prev[j] = j
	}

	for i := 0; i < len(long_s); i += 1 {
		curr[0] = i + 1
		li := long_s[i]
		for j := 0; j < len(short_s); j += 1 {
			cost := 0 if li == short_s[j] else 1
			del := prev[j + 1] + 1
			ins := curr[j] + 1
			sub := prev[j] + cost
			best := del
			if ins < best {
				best = ins
			}
			if sub < best {
				best = sub
			}
			curr[j + 1] = best
		}
		copy(prev[:len(short_s) + 1], curr[:len(short_s) + 1])
	}
	return prev[len(short_s)]
}

// Computes rune-level Levenshtein edit distance using fixed stack buffers, capping inputs at 64 runes.
edit_distance :: proc(a, b: string) -> int {
	a_runes: [MAX_DISTANCE_RUNES]rune
	b_runes: [MAX_DISTANCE_RUNES]rune
	na := decode_capped_runes(a, a_runes[:])
	nb := decode_capped_runes(b, b_runes[:])
	return edit_distance_runes(a_runes[:na], b_runes[:nb])
}

@(private)
compare_bytes :: proc(a, b: string) -> int {
	n := len(a)
	if len(b) < n {
		n = len(b)
	}
	for i in 0 ..< n {
		if a[i] < b[i] {
			return -1
		}
		if a[i] > b[i] {
			return 1
		}
	}
	if len(a) < len(b) {
		return -1
	}
	if len(a) > len(b) {
		return 1
	}
	return 0
}

@(private)
ranked_word_less :: proc(a, b: Ranked_Word) -> bool {
	if a.dist != b.dist {
		return a.dist < b.dist
	}
	if len(a.text) != len(b.text) {
		return len(a.text) < len(b.text)
	}
	return compare_bytes(a.text, b.text) < 0
}

@(private)
sort_ranked_words :: proc(items: []Ranked_Word) {
	for i in 1 ..< len(items) {
		key := items[i]
		j := i - 1
		for j >= 0 && ranked_word_less(key, items[j]) {
			items[j + 1] = items[j]
			j -= 1
		}
		items[j + 1] = key
	}
}
