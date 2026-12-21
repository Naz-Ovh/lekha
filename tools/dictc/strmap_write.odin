package main

import "core:slice"

// Temporary entry point; card B4 replaces this in main.odin.
main :: proc() {}

Str_Entry :: struct {
	key:   string,
	flags: u16,
	vals:  []string,
}

@(private)
strmap_cmp :: proc(a, b: string) -> int {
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
strmap_entry_less :: proc(a, b: Str_Entry) -> bool {
	return strmap_cmp(a.key, b.key) < 0
}

@(private)
strmap_put_u16 :: proc(b: []byte, off: int, v: u16) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
}

@(private)
strmap_put_u32 :: proc(b: []byte, off: int, v: u32) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
	b[off + 2] = byte(v >> 16)
	b[off + 3] = byte(v >> 24)
}

// Builds a string-map section from entries; copies and sorts the input.
str_map_build :: proc(entries: []Str_Entry, allocator := context.allocator) -> (out: []byte, ok: bool) {
	sorted := make([]Str_Entry, len(entries), allocator)
	defer delete(sorted, allocator)
	copy(sorted, entries)
	slice.sort_by(sorted, strmap_entry_less)

	value_count: u64
	pool_len: u64
	for e, i in sorted {
		if i > 0 && strmap_cmp(sorted[i - 1].key, e.key) == 0 {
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
	strmap_put_u32(out, 0, u32(entry_count))
	strmap_put_u32(out, int(entries_end), u32(value_count))
	strmap_put_u32(out, int(pool_start - 4), u32(pool_len))

	pool_cursor: u64
	val_cursor: u64
	for e, i in sorted {
		key_off := pool_cursor
		copy(out[int(pool_start + pool_cursor):], e.key)
		pool_cursor += u64(len(e.key))
		val_first := val_cursor
		for v in e.vals {
			voff := int(values_start + val_cursor * 8)
			strmap_put_u32(out, voff, u32(pool_cursor))
			strmap_put_u32(out, voff + 4, u32(len(v)))
			copy(out[int(pool_start + pool_cursor):], v)
			pool_cursor += u64(len(v))
			val_cursor += 1
		}
		eoff := 4 + i * 16
		strmap_put_u32(out, eoff, u32(key_off))
		strmap_put_u16(out, eoff + 4, u16(len(e.key)))
		strmap_put_u16(out, eoff + 6, e.flags)
		strmap_put_u32(out, eoff + 8, u32(val_first))
		strmap_put_u32(out, eoff + 12, u32(len(e.vals)))
	}
	return out, true
}
