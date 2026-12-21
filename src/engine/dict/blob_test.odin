package dict

import "core:testing"

@(test)
test_blob_embedded_opens :: proc(t: ^testing.T) {
	b, err := blob_open(EMBEDDED)
	testing.expect_value(t, err, Error.None)

	end, ok := trie_walk(b.words, ROOT, "নদী")
	testing.expect(t, ok)
	testing.expect(t, trie_is_word(b.words, end))

	idx, found := str_map_find(b.patterns, "e")
	testing.expect(t, found)
	testing.expect_value(t, str_map_val_count(b.patterns, idx), 8)
}

@(test)
test_blob_bad_magic :: proc(t: ^testing.T) {
	data := make([]u8, len(EMBEDDED))
	defer delete(data)
	copy(data, EMBEDDED)
	data[0] = 'X'
	_, err := blob_open(data)
	testing.expect_value(t, err, Error.Bad_Magic)
}

@(test)
test_blob_bad_version :: proc(t: ^testing.T) {
	data := make([]u8, len(EMBEDDED))
	defer delete(data)
	copy(data, EMBEDDED)
	data[8] = 2
	_, err := blob_open(data)
	testing.expect_value(t, err, Error.Bad_Version)
}

@(test)
test_blob_truncations :: proc(t: ^testing.T) {
	data := make([]u8, len(EMBEDDED))
	defer delete(data)
	copy(data, EMBEDDED)
	for n in 0 ..< 16 {
		_, err := blob_open(data[:n])
		testing.expect(t, err != .None, "short header did not fail")
	}
	_, err := blob_open(data[:len(data) - 1])
	testing.expect(t, err != .None, "truncated section did not fail")
}

@(test)
test_blob_duplicate_and_missing_sections :: proc(t: ^testing.T) {
	data := make([]u8, len(EMBEDDED))
	defer delete(data)
	copy(data, EMBEDDED)
	// Second table entry kind changed to Words (duplicate).
	second := 16 + 12
	data[second] = 1
	data[second + 1] = 0
	data[second + 2] = 0
	data[second + 3] = 0
	_, dup_err := blob_open(data)
	testing.expect_value(t, dup_err, Error.Bad_Section)

	copy(data, EMBEDDED)
	// Second table entry kind changed to an unknown value.
	data[second] = 99
	_, unknown_err := blob_open(data)
	testing.expect_value(t, unknown_err, Error.Bad_Section)

	copy(data, EMBEDDED)
	// Second table entry points past the end of the blob.
	data[second + 4] = 0xFF
	data[second + 5] = 0xFF
	data[second + 6] = 0xFF
	data[second + 7] = 0x7F
	_, bounds_err := blob_open(data)
	testing.expect_value(t, bounds_err, Error.Bad_Section)
}
