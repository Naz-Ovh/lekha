package search

import "core:mem"
import "core:testing"
import "lekha:engine/dict"

@(private)
Suffix_Collector :: struct {
	found_target: bool,
	target:       string,
	count:        int,
}

@(private)
suffix_collect_cb :: proc(word: string, user: rawptr) {
	c := (^Suffix_Collector)(user)
	c.count += 1
	if word == c.target {
		c.found_target = true
	}
}

@(test)
test_is_vowel_and_is_kar :: proc(t: ^testing.T) {
	vowels := [?]rune{
		'\u0985', '\u0986', '\u0987', '\u0988', '\u0989', '\u098a', '\u098b',
		'\u098c', '\u098f', '\u0990', '\u0993', '\u0994', '\u09e1',
		'\u09be', '\u09bf', '\u09c0', '\u09c1', '\u09c2', '\u09c3',
		'\u09c7', '\u09c8', '\u09cb', '\u09cc',
	}
	for r in vowels {
		testing.expectf(t, is_vowel(r), "expected vowel: U+%04X", u32(r))
	}
	testing.expect(t, !is_vowel('\u09c4'))
	testing.expect(t, !is_vowel('ক'))
	testing.expect(t, !is_vowel('a'))

	kars := [?]rune{
		'\u09be', '\u09bf', '\u09c0', '\u09c1', '\u09c2', '\u09c3', '\u09c4',
		'\u09c7', '\u09c8', '\u09cb', '\u09cc',
	}
	for r in kars {
		testing.expectf(t, is_kar(r), "expected kar: U+%04X", u32(r))
	}
	testing.expect(t, !is_kar('\u0985'))
	testing.expect(t, !is_kar('র'))
}

@(test)
test_suffix_join_rules :: proc(t: ^testing.T) {
	buf: [MAX_WORD_BYTES]byte

	n, ok := suffix_join("নদী", "র", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, string(buf[:n]), "নদীর")

	n, ok = suffix_join("বাংলাদেশ", "ের", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, string(buf[:n]), "বাংলাদেশের")

	n, ok = suffix_join("আমি", "ে", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, string(buf[:n]), "আমি\u09af\u09bcে")

	n, ok = suffix_join("জগৎ", "ের", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, string(buf[:n]), "জগতের")

	n, ok = suffix_join("রং", "ের", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, string(buf[:n]), "রঙের")

	n, ok = suffix_join("", "", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, n, 0)

	n, ok = suffix_join("ক", "", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, string(buf[:n]), "ক")

	n, ok = suffix_join("", "র", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, string(buf[:n]), "র")
}

@(test)
test_suffix_join_bounds :: proc(t: ^testing.T) {
	small: [4]byte
	n, ok := suffix_join("নদী", "র", small[:])
	testing.expect(t, !ok)
	testing.expect_value(t, n, 0)

	exact_need := len("আমি\u09af\u09bcে")
	just_short := make([]byte, exact_need - 1)
	defer delete(just_short)
	n, ok = suffix_join("আমি", "ে", just_short)
	testing.expect(t, !ok)
	testing.expect_value(t, n, 0)

	just_fit := make([]byte, exact_need)
	defer delete(just_fit)
	n, ok = suffix_join("আমি", "ে", just_fit)
	testing.expect(t, ok)
	testing.expect_value(t, n, exact_need)
	testing.expect_value(t, string(just_fit[:n]), "আমি\u09af\u09bcে")
}

@(test)
test_suffix_run_nodir_and_zero_alloc :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	w := new(Walker)
	defer free(w)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)

	prev_alloc := context.allocator
	context.allocator = mem.tracking_allocator(&track)

	buf: [MAX_WORD_BYTES]byte
	jn, jok := suffix_join("আমি", "ে", buf[:])
	testing.expect(t, jok)
	testing.expect_value(t, string(buf[:jn]), "আমি\u09af\u09bcে")

	collector := Suffix_Collector{target = "নদীর"}
	suffix_run(w, &b, "nodir", suffix_collect_cb, &collector)

	short_collector := Suffix_Collector{target = "নদীর"}
	suffix_run(w, &b, "no", suffix_collect_cb, &short_collector)

	context.allocator = prev_alloc

	testing.expect(t, collector.count > 0)
	testing.expect(t, collector.found_target)
	testing.expect_value(t, short_collector.count, 0)
	testing.expect_value(t, track.total_allocation_count, 0)
}
