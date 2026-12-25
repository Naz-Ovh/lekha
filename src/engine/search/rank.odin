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

// Computes rune-level Levenshtein edit distance using fixed stack buffers, capping inputs at 64 runes.
edit_distance :: proc(a, b: string) -> int {
	a_runes: [MAX_DISTANCE_RUNES]rune
	b_runes: [MAX_DISTANCE_RUNES]rune
	na := decode_capped_runes(a, a_runes[:])
	nb := decode_capped_runes(b, b_runes[:])

	if na == 0 {
		return nb
	}
	if nb == 0 {
		return na
	}

	// Keep the DP row sized to the shorter sequence.
	short_s := a_runes[:na]
	long_s := b_runes[:nb]
	if nb < na {
		short_s = b_runes[:nb]
		long_s = a_runes[:na]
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
