package dict

import "core:slice"
import "core:testing"

@(private)
Test_Str_Entry :: struct {
	key:   string,
	flags: u16,
	vals:  []string,
}

@(private)
test_strmap_cmp :: proc(a, b: string) -> int {
	n := len(a)
	if len(b) < n {
		n = len(b)
	}
	for i in 0 ..< n {
		ca := a[i]
		cb := b[i]
		if ca < cb {
			return -1
		}
		if ca > cb {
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
test_strmap_less :: proc(a, b: Test_Str_Entry) -> bool {
	return test_strmap_cmp(a.key, b.key) < 0
}

@(private)
test_strmap_put_u16 :: proc(b: []byte, off: int, v: u16) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
}

@(private)
test_strmap_put_u32 :: proc(b: []byte, off: int, v: u32) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
	b[off + 2] = byte(v >> 16)
	b[off + 3] = byte(v >> 24)
}

@(private)
test_strmap_build :: proc(entries: []Test_Str_Entry, allocator := context.allocator) -> (out: []byte, ok: bool) {
	sorted := make([]Test_Str_Entry, len(entries), allocator)
	defer delete(sorted, allocator)
	copy(sorted, entries)
	slice.sort_by(sorted, test_strmap_less)

	value_count: u64
	pool_len: u64
	for e, i in sorted {
		if i > 0 && test_strmap_cmp(sorted[i - 1].key, e.key) == 0 {
			return nil, false
		}
		if len(e.key) > 0xFFFF {
			return nil, false
		}
		if e.flags & ~u16(1) != 0 {
			return nil, false
		}
		value_count += u64(len(e.vals))
		pool_len += u64(len(e.key))
		for v in e.vals {
			pool_len += u64(len(v))
		}
	}
	if value_count > 0xFFFF_FFFF || pool_len > 0xFFFF_FFFF || u64(len(sorted)) > 0xFFFF_FFFF {
		return nil, false
	}

	entry_count := u64(len(sorted))
	entries_end := u64(4) + entry_count * 16
	values_start := entries_end + 4
	pool_start := values_start + value_count * 8 + 4
	total := pool_start + pool_len

	out = make([]byte, int(total), allocator)
	test_strmap_put_u32(out, 0, u32(entry_count))
	test_strmap_put_u32(out, int(entries_end), u32(value_count))
	test_strmap_put_u32(out, int(pool_start - 4), u32(pool_len))

	pool_cursor: u64
	val_cursor: u64
	for e, i in sorted {
		key_off := pool_cursor
		copy(out[int(pool_start + pool_cursor):], e.key)
		pool_cursor += u64(len(e.key))
		val_first := val_cursor
		for v in e.vals {
			voff := int(values_start + val_cursor * 8)
			test_strmap_put_u32(out, voff, u32(pool_cursor))
			test_strmap_put_u32(out, voff + 4, u32(len(v)))
			copy(out[int(pool_start + pool_cursor):], v)
			pool_cursor += u64(len(v))
			val_cursor += 1
		}
		eoff := 4 + i * 16
		test_strmap_put_u32(out, eoff, u32(key_off))
		test_strmap_put_u16(out, eoff + 4, u16(len(e.key)))
		test_strmap_put_u16(out, eoff + 6, e.flags)
		test_strmap_put_u32(out, eoff + 8, u32(val_first))
		test_strmap_put_u32(out, eoff + 12, u32(len(e.vals)))
	}
	return out, true
}

@(test)
test_str_map_empty :: proc(t: ^testing.T) {
	blob, ok := test_strmap_build(nil)
	defer delete(blob)
	testing.expect(t, ok)
	m, err := str_map_open(blob)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, str_map_len(m), 0)
	testing.expect_value(t, str_map_max_key_len(m), 0)
	idx, found := str_map_find(m, "anything")
	testing.expect(t, !found)
	testing.expect_value(t, idx, 0)
}

@(test)
test_str_map_one_entry_no_values :: proc(t: ^testing.T) {
	entries := []Test_Str_Entry{
		{key = "solo", flags = 1, vals = nil},
	}
	blob, ok := test_strmap_build(entries)
	defer delete(blob)
	testing.expect(t, ok)
	m, err := str_map_open(blob)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, str_map_len(m), 1)
	index, found := str_map_find(m, "solo")
	testing.expect(t, found)
	testing.expect_value(t, index, 0)
	testing.expect_value(t, str_map_key(m, 0), "solo")
	testing.expect_value(t, str_map_flags(m, 0), u16(1))
	testing.expect_value(t, str_map_val_count(m, 0), 0)
	testing.expect_value(t, str_map_val(m, 0, 0), "")
	testing.expect_value(t, str_map_max_key_len(m), 4)
}

@(test)
test_str_map_round_trip :: proc(t: ^testing.T) {
	entries := []Test_Str_Entry{
		{key = "apple", flags = 0, vals = []string{"a", "b"}},
		{key = "empty", flags = 1, vals = nil},
		{key = "আম", flags = 0, vals = []string{"mango"}},
		{key = "নদী", flags = 1, vals = []string{"river", "নদ"}},
		{key = "zebra", flags = 0, vals = []string{""}},
	}
	blob, ok := test_strmap_build(entries)
	defer delete(blob)
	testing.expect(t, ok)
	m, err := str_map_open(blob)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, str_map_len(m), 5)

	expected := []string{"apple", "empty", "zebra", "আম", "নদী"}
	for key, i in expected {
		testing.expect_value(t, str_map_key(m, i), key)
		index, found := str_map_find(m, key)
		testing.expect(t, found, "key not found")
		testing.expect_value(t, index, i)
	}
	_, found := str_map_find(m, "banana")
	testing.expect(t, !found)

	testing.expect_value(t, str_map_flags(m, 0), u16(0))
	testing.expect_value(t, str_map_val_count(m, 0), 2)
	testing.expect_value(t, str_map_val(m, 0, 0), "a")
	testing.expect_value(t, str_map_val(m, 0, 1), "b")

	testing.expect_value(t, str_map_flags(m, 1), u16(1))
	testing.expect_value(t, str_map_val_count(m, 1), 0)

	testing.expect_value(t, str_map_val(m, 2, 0), "")
	testing.expect_value(t, str_map_val_count(m, 3), 1)
	testing.expect_value(t, str_map_val(m, 3, 0), "mango")
	testing.expect_value(t, str_map_flags(m, 4), u16(1))
	testing.expect_value(t, str_map_val(m, 4, 0), "river")
	testing.expect_value(t, str_map_val(m, 4, 1), "নদ")

	testing.expect_value(t, str_map_max_key_len(m), len("নদী"))
}

@(test)
test_str_map_duplicate_key_rejected :: proc(t: ^testing.T) {
	entries := []Test_Str_Entry{
		{key = "dup", vals = []string{"one"}},
		{key = "dup", vals = []string{"two"}},
	}
	blob, ok := test_strmap_build(entries)
	if blob != nil {
		delete(blob)
	}
	testing.expect(t, !ok)
}

@(test)
test_str_map_truncations :: proc(t: ^testing.T) {
	entries := []Test_Str_Entry{
		{key = "alpha", flags = 0, vals = []string{"one", "two"}},
		{key = "beta", flags = 1, vals = []string{"three"}},
		{key = "নদী", flags = 0, vals = []string{"river"}},
	}
	blob, ok := test_strmap_build(entries)
	defer delete(blob)
	testing.expect(t, ok)
	for n in 0 ..< len(blob) {
		_, err := str_map_open(blob[:n])
		testing.expect(t, err == .Truncated || err == .Bad_Section, "truncation did not fail cleanly")
	}
	_, err := str_map_open(blob)
	testing.expect_value(t, err, Error.None)
}

@(test)
test_str_map_unsorted_blob :: proc(t: ^testing.T) {
	entries := []Test_Str_Entry{
		{key = "a", vals = []string{"x"}},
		{key = "b", vals = []string{"y"}},
	}
	blob, ok := test_strmap_build(entries)
	defer delete(blob)
	testing.expect(t, ok)
	tmp: [16]u8
	copy(tmp[:], blob[4:20])
	copy(blob[4:20], blob[20:36])
	copy(blob[20:36], tmp[:])
	_, err := str_map_open(blob)
	testing.expect_value(t, err, Error.Bad_Order)
}

@(test)
test_str_map_bad_section :: proc(t: ^testing.T) {
	entries := []Test_Str_Entry{
		{key = "a", flags = 0, vals = []string{"x"}},
	}

	// key_off out of pool bounds
	blob, ok := test_strmap_build(entries)
	testing.expect(t, ok)
	test_strmap_put_u32(blob, 4, 0xFFFF)
	_, err := str_map_open(blob)
	testing.expect_value(t, err, Error.Bad_Section)
	delete(blob)

	// val_first out of value range
	blob, ok = test_strmap_build(entries)
	testing.expect(t, ok)
	test_strmap_put_u32(blob, 12, 5)
	_, err = str_map_open(blob)
	testing.expect_value(t, err, Error.Bad_Section)
	delete(blob)

	// unknown flag bits
	blob, ok = test_strmap_build(entries)
	testing.expect(t, ok)
	test_strmap_put_u16(blob, 10, 2)
	_, err = str_map_open(blob)
	testing.expect_value(t, err, Error.Bad_Section)
	delete(blob)
}
