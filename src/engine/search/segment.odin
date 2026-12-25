package search

import "core:strings"
import "lekha:engine/dict"

// A matched pattern key as an index into blob.patterns and a byte range in fixed input.
Segment :: struct {
	key:   int,
	start: int,
	end:   int,
}

// Normalises roman input into a lowercase key string using upodesh's fix_string rules.
fix_string :: proc(input: string, out: []byte) -> (n: int, ok: bool) {
	s := strings.trim_space(input)
	prev := rune(' ')
	for r in s {
		c := byte(0)
		emit := true
		if (r == 'o' || r == 'O') && !is_ascii_alpha(prev) {
			c = 'O'
		} else if is_ascii_alnum(r) || r == '`' {
			c = byte(r)
			if r >= 'A' && r <= 'Z' {
				c += 'a' - 'A'
			}
		} else {
			emit = false
		}
		if emit {
			if n >= len(out) {
				return 0, false
			}
			out[n] = c
			n += 1
		}
		prev = r
	}
	return n, true
}

// Splits fixed input into longest matching pattern keys, recording byte ranges.
segment :: proc(patterns: dict.Str_Map, fixed: string, out: []Segment) -> (count: int, complete: bool) {
	max_key_len := dict.str_map_max_key_len(patterns)
	p := 0
	for p < len(fixed) {
		if count >= len(out) {
			return count, false
		}
		remaining := len(fixed) - p
		limit := max_key_len
		if remaining < limit {
			limit = remaining
		}
		matched := 0
		key_index := 0
		for length := limit; length >= 1; length -= 1 {
			index, found := dict.str_map_find(patterns, fixed[p:p + length])
			if found {
				matched = length
				key_index = index
				break
			}
		}
		if matched == 0 {
			return count, false
		}
		out[count] = Segment{key = key_index, start = p, end = p + matched}
		count += 1
		p += matched
	}
	return count, true
}

@(private)
is_ascii_alpha :: proc(r: rune) -> bool {
	return (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z')
}

@(private)
is_ascii_alnum :: proc(r: rune) -> bool {
	return is_ascii_alpha(r) || (r >= '0' && r <= '9')
}
