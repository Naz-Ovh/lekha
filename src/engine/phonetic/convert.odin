package phonetic

import "core:unicode/utf8"

// Converts roman input to Bangla with the Avro rule table, without allocating.
@(require_results)
convert :: proc(input: string, out: []byte) -> (n: int, ok: bool) {
	prefix: rune = ' '
	pos := 0
	written := 0
	for pos < len(input) {
		pattern, matched_len, found := find_longest_pattern(input, pos)
		if found {
			end := pos + matched_len
			suffix: rune = ' '
			if end < len(input) {
				suffix, _ = decode_transformed_rune(input, end)
			}
			replacement := pattern_replacement(pattern, prefix, suffix)
			if len(replacement) > len(out) - written {
				return 0, false
			}
			copy(out[written:], replacement)
			written += len(replacement)
			if len(pattern.find) > 0 {
				prefix = rune(pattern.find[len(pattern.find) - 1])
			}
			pos = end
		} else {
			r, width := decode_transformed_rune(input, pos)
			buf, enc_len := utf8.encode_rune(r)
			if enc_len > len(out) - written {
				return 0, false
			}
			copy(out[written:], buf[:enc_len])
			written += enc_len
			prefix = r
			pos += width
		}
	}
	return written, true
}

// Finds the longest PATTERNS entry that matches the transformed input at pos.
@(private)
find_longest_pattern :: proc(input: string, pos: int) -> (pattern: Pattern, matched_len: int, found: bool) {
	for p in PATTERNS {
		if len(p.find) < matched_len {
			continue
		}
		if matches_transformed_prefix(input, pos, p.find) {
			pattern = p
			matched_len = len(p.find)
			found = true
		}
	}
	return pattern, matched_len, found
}

// Checks whether the conditional-lowercased input at pos starts with find.
@(private)
@(require_results)
matches_transformed_prefix :: proc(input: string, pos: int, find: string) -> bool {
	if len(find) > len(input) - pos {
		return false
	}
	for i := 0; i < len(find); i += 1 {
		if transformed_byte(input[pos + i]) != find[i] {
			return false
		}
	}
	return true
}

// Decodes one rune at pos after applying conditional_lowercase to ASCII letters.
@(private)
@(require_results)
decode_transformed_rune :: proc(input: string, pos: int) -> (rune, int) {
	b := input[pos]
	if b < 0x80 {
		return rune(transformed_byte(b)), 1
	}
	return utf8.decode_rune_in_string(input[pos:])
}

// Applies conditional_lowercase to one ASCII byte; other bytes pass through.
@(private)
@(require_results)
transformed_byte :: proc(b: u8) -> u8 {
	if b >= 'A' && b <= 'Z' {
		lower := b + ('a' - 'A')
		switch lower {
		case 'o', 'i', 'u', 'd', 'g', 'j', 'n', 'r', 's', 't', 'y', 'z':
			return b
		}
		return lower
	}
	return b
}

// Picks the first satisfied rule's replacement, otherwise the default.
@(private)
@(require_results)
pattern_replacement :: proc(pattern: Pattern, prefix, suffix: rune) -> string {
	for rule in pattern.rules {
		satisfied := true
		for m in rule.matches {
			if !match_satisfies(m, prefix, suffix) {
				satisfied = false
				break
			}
		}
		if satisfied {
			return rule.replace
		}
	}
	return pattern.default_replacement
}

// Checks one rule condition against the prefix and suffix chars.
@(private)
@(require_results)
match_satisfies :: proc(m: Match, prefix, suffix: rune) -> bool {
	ch := prefix if m.kind == .Prefix_Is || m.kind == .Prefix_Is_Not else suffix
	hit := false
	switch m.type {
	case .Vowel:
		hit = is_vowel_rune(ch)
	case .Consonant:
		hit = is_consonant_rune(ch)
	case .Punctuation:
		hit = is_punctuation_rune(ch)
	case .Number:
		hit = is_number_rune(ch)
	case .Char:
		hit = ch == rune(m.char)
	}
	switch m.kind {
	case .Prefix_Is, .Suffix_Is:
		return hit
	case .Prefix_Is_Not, .Suffix_Is_Not:
		return !hit
	}
	return false
}

@(private)
@(require_results)
is_vowel_rune :: proc(c: rune) -> bool {
	switch c {
	case 'a', 'e', 'i', 'o', 'u', 'A', 'E', 'I', 'O', 'U':
		return true
	}
	return false
}

@(private)
@(require_results)
is_ascii_alpha :: proc(c: rune) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

@(private)
@(require_results)
is_consonant_rune :: proc(c: rune) -> bool {
	return is_ascii_alpha(c) && !is_vowel_rune(c)
}

@(private)
@(require_results)
is_punctuation_rune :: proc(c: rune) -> bool {
	return !is_ascii_alpha(c)
}

@(private)
@(require_results)
is_number_rune :: proc(c: rune) -> bool {
	return c >= '0' && c <= '9'
}
