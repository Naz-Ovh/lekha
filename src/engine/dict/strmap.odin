package dict

import "core:strings"

Error :: enum u8 {
	None,
	Truncated,
	Bad_Magic,
	Bad_Version,
	Bad_Section,
	Bad_Order,
}

Str_Map :: struct {
	raw:         string,
	entry_count: int,
	value_count: int,
	max_key_len: int,
}

@(private)
strmap_view :: proc(data: []byte) -> string {
	if len(data) == 0 {
		return ""
	}
	return strings.string_from_ptr((^byte)(raw_data(data)), len(data))
}

@(private)
strmap_get_u16 :: proc(s: string, off: int) -> u16 {
	return u16(s[off]) | (u16(s[off + 1]) << 8)
}

@(private)
strmap_get_u32 :: proc(s: string, off: int) -> u32 {
	return u32(s[off]) |
		(u32(s[off + 1]) << 8) |
		(u32(s[off + 2]) << 16) |
		(u32(s[off + 3]) << 24)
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
strmap_pool_start :: proc(m: Str_Map) -> int {
	return 4 + m.entry_count * 16 + 4 + m.value_count * 8 + 4
}

@(private)
strmap_pool_slice :: proc(m: Str_Map, off: int, length: int) -> string {
	start := strmap_pool_start(m) + off
	return m.raw[start : start + length]
}

@(private)
strmap_key_at :: proc(m: Str_Map, index: int) -> string {
	eoff := 4 + index * 16
	key_off := int(strmap_get_u32(m.raw, eoff))
	key_len := int(strmap_get_u16(m.raw, eoff + 4))
	return strmap_pool_slice(m, key_off, key_len)
}

// Opens and validates a string-map section without allocating.
str_map_open :: proc(data: []byte) -> (m: Str_Map, err: Error) {
	total := u64(len(data))
	if total < 4 {
		return m, .Truncated
	}
	raw := strmap_view(data)
	entry_count_u := strmap_get_u32(raw, 0)
	entries_end := u64(4) + u64(entry_count_u) * 16
	if entries_end + 4 > total {
		return m, .Truncated
	}
	value_count_u := strmap_get_u32(raw, int(entries_end))
	values_end := entries_end + 4 + u64(value_count_u) * 8
	if values_end + 4 > total {
		return m, .Truncated
	}
	pool_len_u := strmap_get_u32(raw, int(values_end))
	pool_start := values_end + 4
	pool_end := pool_start + u64(pool_len_u)
	if pool_end > total {
		return m, .Truncated
	}
	if pool_end != total {
		return m, .Bad_Section
	}

	entry_count := int(entry_count_u)
	value_count := int(value_count_u)
	values_start := int(entries_end) + 4
	max_key_len := 0
	prev_key := ""
	for i in 0 ..< entry_count {
		eoff := 4 + i * 16
		key_off := strmap_get_u32(raw, eoff)
		key_len := strmap_get_u16(raw, eoff + 4)
		flags := strmap_get_u16(raw, eoff + 6)
		val_first := strmap_get_u32(raw, eoff + 8)
		val_count := strmap_get_u32(raw, eoff + 12)
		if flags & ~u16(1) != 0 {
			return m, .Bad_Section
		}
		if u64(key_off) + u64(key_len) > u64(pool_len_u) {
			return m, .Bad_Section
		}
		if u64(val_first) + u64(val_count) > u64(value_count_u) {
			return m, .Bad_Section
		}
		kstart := int(pool_start) + int(key_off)
		key := raw[kstart : kstart + int(key_len)]
		if i > 0 && strmap_cmp(prev_key, key) >= 0 {
			return m, .Bad_Order
		}
		prev_key = key
		if int(key_len) > max_key_len {
			max_key_len = int(key_len)
		}
	}
	for j in 0 ..< value_count {
		voff := values_start + j * 8
		off := strmap_get_u32(raw, voff)
		length := strmap_get_u32(raw, voff + 4)
		if u64(off) + u64(length) > u64(pool_len_u) {
			return m, .Bad_Section
		}
	}

	m = Str_Map{
		raw         = raw,
		entry_count = entry_count,
		value_count = value_count,
		max_key_len = max_key_len,
	}
	return m, .None
}

// Binary-searches the sorted entry table for a key.
str_map_find :: proc(m: Str_Map, key: string) -> (index: int, ok: bool) {
	lo := 0
	hi := m.entry_count
	for lo < hi {
		mid := lo + (hi - lo) / 2
		k := strmap_key_at(m, mid)
		cmp := strmap_cmp(k, key)
		if cmp == 0 {
			return mid, true
		}
		if cmp < 0 {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	return 0, false
}

// Returns the key at index as a view into the source data.
str_map_key :: proc(m: Str_Map, index: int) -> string {
	if index < 0 || index >= m.entry_count {
		return ""
	}
	return strmap_key_at(m, index)
}

// Returns the flags field of the entry at index.
str_map_flags :: proc(m: Str_Map, index: int) -> u16 {
	if index < 0 || index >= m.entry_count {
		return 0
	}
	return strmap_get_u16(m.raw, 4 + index * 16 + 6)
}

// Returns the number of values of the entry at index.
str_map_val_count :: proc(m: Str_Map, index: int) -> int {
	if index < 0 || index >= m.entry_count {
		return 0
	}
	return int(strmap_get_u32(m.raw, 4 + index * 16 + 12))
}

// Returns value j of the entry at index as a view into the source data.
str_map_val :: proc(m: Str_Map, index: int, j: int) -> string {
	if index < 0 || index >= m.entry_count {
		return ""
	}
	eoff := 4 + index * 16
	val_first := int(strmap_get_u32(m.raw, eoff + 8))
	val_count := int(strmap_get_u32(m.raw, eoff + 12))
	if j < 0 || j >= val_count {
		return ""
	}
	voff := 4 + m.entry_count * 16 + 4 + (val_first + j) * 8
	off := int(strmap_get_u32(m.raw, voff))
	length := int(strmap_get_u32(m.raw, voff + 4))
	return strmap_pool_slice(m, off, length)
}

// Returns the number of entries.
str_map_len :: proc(m: Str_Map) -> int {
	return m.entry_count
}

// Returns the longest key length in bytes, computed when the map was opened.
str_map_max_key_len :: proc(m: Str_Map) -> int {
	return m.max_key_len
}
