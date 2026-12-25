package search

import "core:testing"
import "lekha:engine/dict"

@(private)
GOLDEN_FIX_STRING :: #load("testdata/fix_string_golden.tsv", string)

@(private)
test_fix_string_columns :: proc(line: string) -> (input, expected: string, ok: bool) {
	for i in 0 ..< len(line) {
		if line[i] == '\t' {
			return line[:i], line[i + 1:], true
		}
	}
	return "", "", false
}

@(test)
test_fix_string_golden :: proc(t: ^testing.T) {
	text := GOLDEN_FIX_STRING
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
		if len(line) > 0 && line[len(line) - 1] == '\r' {
			line = line[:len(line) - 1]
		}
		input, expected, ok := test_fix_string_columns(line)
		if !ok {
			testing.fail_now(t, "bad golden line")
		}
		buf: [64]byte
		n, fixed_ok := fix_string(input, buf[:])
		testing.expect(t, fixed_ok)
		testing.expect_value(t, string(buf[:n]), expected)
	}
}

@(test)
test_fix_string_edges :: proc(t: ^testing.T) {
	buf: [64]byte
	n, ok := fix_string("  OsOm  ", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, string(buf[:n]), "Osom")

	n, ok = fix_string("ooo", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, string(buf[:n]), "Ooo")

	n, ok = fix_string("", buf[:])
	testing.expect(t, ok)
	testing.expect_value(t, n, 0)

	n, ok = fix_string("abc", buf[:2])
	testing.expect(t, !ok)
	testing.expect_value(t, n, 0)
}

@(test)
test_segment_dhn :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	segs: [MAX_SEGMENTS]Segment
	count, complete := segment(b.patterns, "dhn", segs[:])
	testing.expect(t, complete)
	testing.expect_value(t, count, 1)
	testing.expect_value(t, dict.str_map_key(b.patterns, segs[0].key), "dhn")
	testing.expect_value(t, segs[0].start, 0)
	testing.expect_value(t, segs[0].end, 3)
}

@(test)
test_segment_ami_rejoins :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	fixed := "ami"
	segs: [MAX_SEGMENTS]Segment
	count, complete := segment(b.patterns, fixed, segs[:])
	testing.expect(t, complete)
	testing.expect(t, count >= 1)

	joined: [64]byte
	jn := 0
	pos := 0
	for i in 0 ..< count {
		// Segments must cover fixed contiguously and name their exact slice.
		testing.expect_value(t, segs[i].start, pos)
		testing.expect(t, segs[i].end > segs[i].start)
		key := dict.str_map_key(b.patterns, segs[i].key)
		testing.expect_value(t, key, fixed[segs[i].start:segs[i].end])
		copy(joined[jn:], key)
		jn += len(key)
		pos = segs[i].end
	}
	testing.expect_value(t, pos, len(fixed))
	testing.expect_value(t, string(joined[:jn]), fixed)
}

@(test)
test_segment_incomplete_and_full :: proc(t: ^testing.T) {
	b, err := dict.blob_open(dict.EMBEDDED)
	testing.expect_value(t, err, dict.Error.None)

	segs: [MAX_SEGMENTS]Segment
	count, complete := segment(b.patterns, "dhn@", segs[:])
	testing.expect(t, !complete)
	testing.expect_value(t, count, 1)

	empty: [0]Segment
	count, complete = segment(b.patterns, "", empty[:])
	testing.expect(t, complete)
	testing.expect_value(t, count, 0)

	count, complete = segment(b.patterns, "dhn", empty[:])
	testing.expect(t, !complete)
	testing.expect_value(t, count, 0)
}
