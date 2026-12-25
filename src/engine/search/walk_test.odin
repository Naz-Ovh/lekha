package search

import "core:mem"
import "core:testing"
import "lekha:engine/dict"

@(private)
GOLDEN_SUGGEST :: #load("testdata/suggest_golden.tsv", string)

@(private)
test_split_tsv_line :: proc(line: string) -> (input, rest: string, ok: bool) {
	for i in 0 ..< len(line) {
		if line[i] == '\t' {
			return line[:i], line[i + 1:], true
		}
	}
	return "", "", false
}

@(private)
test_split_pipe :: proc(s: string, out: []string) -> int {
	if len(s) == 0 {
		return 0
	}
	count := 0
	start := 0
	for i := 0; i <= len(s); i += 1 {
		if i < len(s) && s[i] != '|' {
			continue
		}
		if count < len(out) {
			out[count] = s[start:i]
			count += 1
		}
		start = i + 1
	}
	return count
}

@(private)
test_sort_strings :: proc(items: []string) {
	for i in 1 ..< len(items) {
		key := items[i]
		j := i - 1
		for j >= 0 && items[j] > key {
			items[j + 1] = items[j]
			j -= 1
		}
		items[j + 1] = key
	}
}

@(private)
test_collect_words :: proc(
	w: ^Walker,
	count: int,
	buf: ^[MAX_WORDS][MAX_WORD_BYTES]byte,
	words: ^[MAX_WORDS]string,
) -> bool {
	for i in 0 ..< count {
		n, ok := walker_word(w, i, buf[i][:])
		if !ok {
			return false
		}
		words[i] = string(buf[i][:n])
	}
	return true
}

@(test)
test_walker_golden :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	w := new(Walker)
	defer free(w)

	text := GOLDEN_SUGGEST
	start := 0
	for i := 0; i <= len(text); i += 1 {
		if i < len(text) && text[i] != '\n' {
			continue
		}
		line := text[start:i]
		start = i + 1
		if len(line) == 0 {
			continue
		}
		if line[len(line) - 1] == '\r' {
			line = line[:len(line) - 1]
		}
		input, expected_raw, ok := test_split_tsv_line(line)
		if !ok {
			testing.fail_now(t, "bad golden line")
		}

		expected: [MAX_WORDS]string
		exp_count := test_split_pipe(expected_raw, expected[:])
		test_sort_strings(expected[:exp_count])

		count, truncated := walker_run(w, &b, input)
		testing.expectf(t, !truncated, "unexpected truncation for %q", input)

		actual_buf: [MAX_WORDS][MAX_WORD_BYTES]byte
		actual: [MAX_WORDS]string
		testing.expect(t, test_collect_words(w, count, &actual_buf, &actual))
		test_sort_strings(actual[:count])

		testing.expectf(t, count == exp_count, "input %q: got %d words, expected %d", input, count, exp_count)
		min_count := count
		if exp_count < min_count {
			min_count = exp_count
		}
		for k in 0 ..< min_count {
			testing.expectf(
				t,
				actual[k] == expected[k],
				"input %q[%d]: got %q, expected %q",
				input,
				k,
				actual[k],
				expected[k],
			)
		}
	}
}

@(test)
test_walker_nodi_includes_nodi :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	w := new(Walker)
	defer free(w)

	count, truncated := walker_run(w, &b, "nodi")
	testing.expect(t, !truncated)
	testing.expect(t, count > 0)

	buf: [MAX_WORD_BYTES]byte
	found := false
	for i in 0 ..< count {
		n, ok := walker_word(w, i, buf[:])
		testing.expect(t, ok)
		if string(buf[:n]) == "নদী" {
			found = true
		}
	}
	testing.expect(t, found)
}

@(test)
test_walker_empty_and_incomplete :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	w := new(Walker)
	defer free(w)

	cases := [?]string{"", "   ", "6t``", "6t`", "t6th"}
	for input in cases {
		count, truncated := walker_run(w, &b, input)
		testing.expectf(t, !truncated, "input %q should not truncate", input)
		testing.expectf(t, count == 0, "input %q: got %d words, expected 0", input, count)
	}
}

@(test)
test_walker_word_bounds_and_zero_alloc :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	w := new(Walker)
	defer free(w)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)

	prev_alloc := context.allocator
	context.allocator = mem.tracking_allocator(&track)
	count, truncated := walker_run(w, &b, "sari")
	buf: [MAX_WORD_BYTES]byte
	for i in 0 ..< count {
		_, ok := walker_word(w, i, buf[:])
		testing.expect(t, ok)
	}
	small: [1]byte
	_, small_ok := walker_word(w, 0, small[:])
	_, neg_ok := walker_word(w, -1, buf[:])
	_, oob_ok := walker_word(w, count, buf[:])
	context.allocator = prev_alloc

	testing.expect(t, !truncated)
	testing.expect(t, count > 0)
	testing.expect(t, !small_ok)
	testing.expect(t, !neg_ok)
	testing.expect(t, !oob_ok)
	testing.expect_value(t, track.total_allocation_count, 0)
}
