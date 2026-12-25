package search

import "core:mem"
import "core:strings"
import "core:testing"
import "lekha:engine/dict"
import "lekha:engine/phonetic"

@(private)
test_contains_string :: proc(items: []string, target: string) -> bool {
	for item in items {
		if item == target {
			return true
		}
	}
	return false
}

@(private)
test_exact_convert :: proc(input: string, buf: []byte) -> string {
	n, ok := phonetic.convert(input, buf)
	if !ok {
		return ""
	}
	return string(buf[:n])
}

@(test)
test_edit_distance_basic_and_cap :: proc(t: ^testing.T) {
	testing.expect_value(t, edit_distance("", ""), 0)
	testing.expect_value(t, edit_distance("", "abc"), 3)
	testing.expect_value(t, edit_distance("abc", ""), 3)
	testing.expect_value(t, edit_distance("kitten", "sitting"), 3)
	testing.expect_value(t, edit_distance("নদির", "নদীর"), 1)
	testing.expect_value(t, edit_distance("আমি", "আমি"), 0)

	// Inputs beyond 64 runes are capped at the first 64 runes.
	long_a := strings.repeat("a", 70)
	defer delete(long_a)
	base_64 := strings.repeat("a", 64)
	defer delete(base_64)
	long_c := strings.concatenate({base_64, "1234567890"})
	defer delete(long_c)
	testing.expect_value(t, edit_distance(long_a, long_c), 0)

	// A difference inside the first 64 runes is still counted.
	base_63 := strings.repeat("a", 63)
	defer delete(base_63)
	diff_63 := strings.concatenate({base_63, "b", "xxxxxx"})
	defer delete(diff_63)
	testing.expect_value(t, edit_distance(long_a, diff_63), 1)
}

@(test)
test_suggest_nodir_order_and_english :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := suggester_create(&b)
	defer suggester_destroy(s)

	opts := Options{
		max_candidates = 10,
		show_english   = true,
		autocorrect    = true,
	}
	cands := suggest(s, "nodir", "", opts)
	testing.expect(t, len(cands) >= 3)
	testing.expect_value(t, cands[0], "নদির")
	testing.expect(t, test_contains_string(cands[1:len(cands) - 1], "নদীর"))
	testing.expect_value(t, cands[len(cands) - 1], "nodir")

	// No duplicates anywhere in the returned list.
	for i in 0 ..< len(cands) {
		for j in i + 1 ..< len(cands) {
			testing.expectf(t, cands[i] != cands[j], "duplicate %q at %d and %d", cands[i], i, j)
		}
	}
}

@(test)
test_suggest_pick_and_truncation :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := suggester_create(&b)
	defer suggester_destroy(s)

	opts := Options{
		max_candidates = 10,
		show_english   = true,
		autocorrect    = true,
	}
	cands := suggest(s, "ami", "আমী", opts)
	exact_buf: [MAX_WORD_BYTES]byte
	exact := test_exact_convert("ami", exact_buf[:])
	testing.expect(t, len(cands) >= 2)
	testing.expect_value(t, cands[0], exact)
	testing.expect_value(t, cands[1], "আমী")
	testing.expect_value(t, cands[len(cands) - 1], "ami")

	// max_candidates=2 with show_english=true yields [exact, typed].
	opts_two := Options{
		max_candidates = 2,
		show_english   = true,
		autocorrect    = true,
	}
	two := suggest(s, "nodir", "নদীর", opts_two)
	testing.expect_value(t, len(two), 2)
	testing.expect_value(t, two[0], "নদির")
	testing.expect_value(t, two[1], "nodir")

	// max_candidates clamps: 0 -> 1, 99 -> <= 10.
	opts_zero := Options{
		max_candidates = 0,
		show_english   = true,
		autocorrect    = true,
	}
	one := suggest(s, "nodir", "নদীর", opts_zero)
	testing.expect_value(t, len(one), 1)
	testing.expect_value(t, one[0], "নদির")

	opts_huge := Options{
		max_candidates = 99,
		show_english   = true,
		autocorrect    = true,
	}
	many := suggest(s, "ami", "", opts_huge)
	testing.expect(t, len(many) >= 1 && len(many) <= 10)
	testing.expect_value(t, many[0], exact)
	testing.expect_value(t, many[len(many) - 1], "ami")

	// Without show_english, typed is omitted.
	opts_no_en := Options{
		max_candidates = 10,
		show_english   = false,
		autocorrect    = true,
	}
	no_en := suggest(s, "nodir", "", opts_no_en)
	testing.expect(t, !test_contains_string(no_en, "nodir"))
}

@(test)
test_suggest_autocorrect_listed_not_first :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	// Pick a real autocorrect entry whose converted output differs from convert(key).
	key := ".bd"
	idx, found := dict.str_map_find(b.autocorrect, key)
	testing.expect(t, found)
	val_roman := dict.str_map_val(b.autocorrect, idx, 0)

	exact_buf: [MAX_WORD_BYTES]byte
	auto_buf: [MAX_WORD_BYTES]byte
	exact := test_exact_convert(key, exact_buf[:])
	auto_bangla := test_exact_convert(val_roman, auto_buf[:])
	testing.expect(t, exact != auto_bangla)

	s := suggester_create(&b)
	defer suggester_destroy(s)

	on := suggest(s, key, "", Options{max_candidates = 10, show_english = true, autocorrect = true})
	testing.expect_value(t, on[0], exact)
	testing.expect(t, test_contains_string(on[1:], auto_bangla))
	testing.expect_value(t, on[len(on) - 1], key)

	off := suggest(s, key, "", Options{max_candidates = 10, show_english = true, autocorrect = false})
	testing.expect_value(t, off[0], exact)
	testing.expect(t, !test_contains_string(off, auto_bangla))
	testing.expect_value(t, off[len(off) - 1], key)
}

@(test)
test_suggest_empty_and_zero_alloc :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	s := suggester_create(&b)
	defer suggester_destroy(s)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)

	prev_alloc := context.allocator
	context.allocator = mem.tracking_allocator(&track)

	empty := suggest(s, "", "", Options{max_candidates = 10, show_english = true, autocorrect = true})
	testing.expect_value(t, len(empty), 1)
	testing.expect_value(t, empty[0], "")

	opts := Options{max_candidates = 10, show_english = true, autocorrect = true}
	c1 := suggest(s, "nodir", "", opts)
	testing.expect(t, len(c1) >= 2)
	c2 := suggest(s, "ami", "আমী", opts)
	testing.expect(t, len(c2) >= 2)
	c3 := suggest(s, ".bd", "", opts)
	testing.expect(t, len(c3) >= 2)

	// Dedup keeps pick if it equals typed rather than duplicating at end.
	c4 := suggest(s, "ami", "ami", opts)
	testing.expect_value(t, c4[1], "ami")
	count_ami := 0
	for item in c4 {
		if item == "ami" {
			count_ami += 1
		}
	}
	testing.expect_value(t, count_ami, 1)

	context.allocator = prev_alloc
	testing.expect_value(t, track.total_allocation_count, 0)
}
