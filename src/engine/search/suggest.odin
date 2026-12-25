package search

import "core:mem"
import "lekha:engine/dict"
import "lekha:engine/phonetic"

@(private)
MAX_CANDIDATES :: 10
@(private)
MAX_DICT_CANDIDATES :: 256
@(private)
DICT_POOL_BYTES :: 32 * 1024
@(private)
CONVERT_BUF_BYTES :: 2048
@(private)
RESULT_POOL_BYTES :: 12 * 1024

// Candidate assembly options controlling list size, English fallback, and autocorrect listing.
Options :: struct {
	max_candidates: int,
	show_english:   bool,
	autocorrect:    bool,
}

// Reusable, allocation-free candidate list builder backed by fixed internal buffers.
Suggester :: struct {
	blob:             ^dict.Blob,
	walker:           ^Walker,
	dict_words:       [MAX_DICT_CANDIDATES]Ranked_Word,
	dict_count:       int,
	dict_pool:        [DICT_POOL_BYTES]byte,
	dict_pool_used:   int,
	exact_buf:        [CONVERT_BUF_BYTES]byte,
	exact_len:        int,
	exact_runes:      [MAX_DISTANCE_RUNES]rune,
	exact_rune_len:   int,
	result_pool:      [RESULT_POOL_BYTES]byte,
	result_pool_used: int,
	result:           [MAX_CANDIDATES]string,
	result_count:     int,
}

// Allocates a Suggester and its internal dictionary walker once using allocator.
@(require_results)
suggester_create :: proc(b: ^dict.Blob, allocator := context.allocator) -> ^Suggester {
	s_raw, s_err := mem.alloc_bytes_non_zeroed(size_of(Suggester), align_of(Suggester), allocator)
	if s_err != .None || len(s_raw) < size_of(Suggester) {
		return nil
	}
	w_raw, w_err := mem.alloc_bytes_non_zeroed(size_of(Walker), align_of(Walker), allocator)
	if w_err != .None || len(w_raw) < size_of(Walker) {
		free(raw_data(s_raw), allocator)
		return nil
	}
	w := (^Walker)(raw_data(w_raw))
	w.state_count = 0
	w.word_count = 0
	w.truncated = false
	w.seen_gen = 0
	for i in 0 ..< FRONTIER_SEEN_SLOTS {
		w.seen_gens[i] = 0
	}

	s := (^Suggester)(raw_data(s_raw))
	s.blob = b
	s.walker = w
	s.dict_count = 0
	s.dict_pool_used = 0
	s.exact_len = 0
	s.exact_rune_len = 0
	s.result_pool_used = 0
	s.result_count = 0
	return s
}

// Releases a Suggester and its internal dictionary walker.
suggester_destroy :: proc(s: ^Suggester, allocator := context.allocator) {
	if s == nil {
		return
	}
	free(s.walker, allocator)
	free(s, allocator)
}

@(private)
result_contains :: proc(s: ^Suggester, text: string) -> bool {
	for i in 0 ..< s.result_count {
		if s.result[i] == text {
			return true
		}
	}
	return false
}

@(private)
result_append :: proc(s: ^Suggester, text: string, limit: int) -> bool {
	if s.result_count >= limit || s.result_count >= MAX_CANDIDATES {
		return false
	}
	if result_contains(s, text) {
		return false
	}
	avail := len(s.result_pool) - s.result_pool_used
	if len(text) > avail {
		return false
	}
	start := s.result_pool_used
	copy(s.result_pool[start:], text)
	s.result_pool_used += len(text)
	s.result[s.result_count] = string(s.result_pool[start:s.result_pool_used])
	s.result_count += 1
	return true
}

@(private)
dict_collect_word :: proc(s: ^Suggester, word: string) {
	if s.dict_count >= MAX_DICT_CANDIDATES {
		return
	}
	if result_contains(s, word) {
		return
	}
	for i in 0 ..< s.dict_count {
		if s.dict_words[i].text == word {
			return
		}
	}
	if len(word) > len(s.dict_pool) - s.dict_pool_used {
		return
	}
	start := s.dict_pool_used
	copy(s.dict_pool[start:], word)
	s.dict_pool_used += len(word)
	word_runes: [MAX_DISTANCE_RUNES]rune
	wn := decode_capped_runes(string(s.dict_pool[start:s.dict_pool_used]), word_runes[:])
	s.dict_words[s.dict_count] = Ranked_Word{
		text = string(s.dict_pool[start:s.dict_pool_used]),
		dist = edit_distance_runes(word_runes[:wn], s.exact_runes[:s.exact_rune_len]),
	}
	s.dict_count += 1
}

@(private)
suffix_emit_cb :: proc(word: string, user: rawptr) {
	s := (^Suggester)(user)
	dict_collect_word(s, word)
}

@(private)
convert_or_raw :: proc(input: string, out: []byte) -> string {
	n, ok := phonetic.convert(input, out)
	if ok {
		return string(out[:n])
	}
	fallback_len := len(input)
	if fallback_len > len(out) {
		fallback_len = len(out)
	}
	copy(out[:fallback_len], input[:fallback_len])
	return string(out[:fallback_len])
}

// Builds a deduplicated, ranked candidate list borrowed until the next call; always returns len >= 1.
suggest :: proc(s: ^Suggester, typed: string, pick: string, opts: Options) -> []string {
	s.dict_count = 0
	s.dict_pool_used = 0
	s.result_count = 0
	s.result_pool_used = 0

	max_cands := clamp(opts.max_candidates, 1, MAX_CANDIDATES)
	exact := convert_or_raw(typed, s.exact_buf[:])
	s.exact_len = len(exact)
	s.exact_rune_len = decode_capped_runes(exact, s.exact_runes[:])

	// Index 0 is always the exact Avro conversion.
	_ = result_append(s, exact, max_cands)
	if max_cands == 1 {
		return s.result[:s.result_count]
	}

	body_limit := max_cands
	if opts.show_english {
		body_limit = max_cands - 1
	}

	if len(pick) > 0 {
		_ = result_append(s, pick, body_limit)
	}

	if s.blob != nil && s.result_count < body_limit {
		word_count, _ := walker_run(s.walker, s.blob, typed)
		word_buf: [MAX_WORD_BYTES]byte
		for i in 0 ..< word_count {
			wn, wok := walker_word(s.walker, i, word_buf[:])
			if wok {
				dict_collect_word(s, string(word_buf[:wn]))
			}
		}
		suffix_run(s.walker, s.blob, typed, suffix_emit_cb, s)
		sort_ranked_words(s.dict_words[:s.dict_count])
		for i in 0 ..< s.dict_count {
			if s.result_count >= body_limit {
				break
			}
			_ = result_append(s, s.dict_words[i].text, body_limit)
		}
	}

	if opts.autocorrect && s.blob != nil && s.result_count < body_limit {
		idx, found := dict.str_map_find(s.blob.autocorrect, typed)
		if found && dict.str_map_val_count(s.blob.autocorrect, idx) > 0 {
			auto_roman := dict.str_map_val(s.blob.autocorrect, idx, 0)
			auto_buf: [CONVERT_BUF_BYTES]byte
			auto_bangla := convert_or_raw(auto_roman, auto_buf[:])
			_ = result_append(s, auto_bangla, body_limit)
		}
	}

	if opts.show_english {
		_ = result_append(s, typed, max_cands)
	}

	return s.result[:s.result_count]
}
