package search

import "core:unicode/utf8"
import "lekha:engine/dict"

@(private)
YA_PHALA_NUKTA :: "\u09af\u09bc"
@(private)
BANGLA_TA :: "\u09a4"
@(private)
BANGLA_NGA :: "\u0999"

// Reports whether r is a Bangla independent vowel or vowel sign (kar).
is_vowel :: proc(r: rune) -> bool {
	switch r {
	case '\u0985' ..= '\u098c',
		'\u098f',
		'\u0990',
		'\u0993',
		'\u0994',
		'\u09e1',
		'\u09be' ..= '\u09c3',
		'\u09c7',
		'\u09c8',
		'\u09cb',
		'\u09cc':
		return true
	}
	return false
}

// Reports whether r is a Bangla dependent vowel sign (kar), including U+09C4.
is_kar :: proc(r: rune) -> bool {
	switch r {
	case '\u09be' ..= '\u09c4',
		'\u09c7',
		'\u09c8',
		'\u09cb',
		'\u09cc':
		return true
	}
	return false
}

// Joins base and suffix using Bangla sandhi rules into out without allocating.
suffix_join :: proc(base: string, suffix: string, out: []byte) -> (n: int, ok: bool) {
	prefix := base
	mid := ""

	if len(base) > 0 && len(suffix) > 0 {
		last_rune, last_size := utf8.decode_last_rune_in_string(base)
		first_rune, _ := utf8.decode_rune_in_string(suffix)

		if is_vowel(last_rune) && is_kar(first_rune) {
			mid = YA_PHALA_NUKTA
		} else if last_rune == '\u09ce' {
			prefix = base[:len(base) - last_size]
			mid = BANGLA_TA
		} else if last_rune == '\u0982' {
			prefix = base[:len(base) - last_size]
			mid = BANGLA_NGA
		}
	}

	if len(prefix) > len(out) ||
		len(mid) > len(out) - len(prefix) ||
		len(suffix) > len(out) - len(prefix) - len(mid) {
		return 0, false
	}

	copy(out[0:], prefix)
	off := len(prefix)
	copy(out[off:], mid)
	off += len(mid)
	copy(out[off:], suffix)
	off += len(suffix)
	return off, true
}

// Emits dictionary words joined with matching suffixes from b.suffix without allocating.
suffix_run :: proc(
	w: ^Walker,
	b: ^dict.Blob,
	input: string,
	emit: proc(word: string, user: rawptr),
	user: rawptr,
) {
	if w == nil || b == nil || emit == nil {
		return
	}

	fixed_buf: [MAX_INPUT_BYTES]byte
	fixed_len, fixed_ok := fix_string(input, fixed_buf[:])
	if !fixed_ok || fixed_len <= 2 {
		return
	}
	fixed := string(fixed_buf[:fixed_len])

	max_suf := dict.str_map_max_key_len(b.suffix)
	if max_suf <= 0 {
		return
	}
	start_i := 1
	if len(fixed) - max_suf > start_i {
		start_i = len(fixed) - max_suf
	}

	word_buf: [MAX_WORD_BYTES]byte
	joined_buf: [MAX_WORD_BYTES]byte
	for i in start_i ..< len(fixed) {
		suffix_key := fixed[i:]
		idx, found := dict.str_map_find(b.suffix, suffix_key)
		if !found {
			continue
		}
		val_count := dict.str_map_val_count(b.suffix, idx)
		if val_count == 0 {
			continue
		}

		word_count, _ := walker_run_fixed(w, b, fixed[:i])
		for wi in 0 ..< word_count {
			wn, wok := walker_word(w, wi, word_buf[:])
			if !wok {
				continue
			}
			base := string(word_buf[:wn])
			for vi in 0 ..< val_count {
				suf := dict.str_map_val(b.suffix, idx, vi)
				jn, jok := suffix_join(base, suf, joined_buf[:])
				if !jok {
					continue
				}
				emit(string(joined_buf[:jn]), user)
			}
		}
	}
}
