package store

import "core:mem"
import "core:strings"

PICKS_MAX :: 10_000
PICK_KEY_MAX :: 64
PICK_VAL_MAX :: 256

@(private)
INDEX_SLOTS :: 16384

@(private)
PICK_MAGIC := "LKPICKS1"

@(private)
Picks_Entry :: struct {
	key:     [PICK_KEY_MAX]u8,
	key_len: u16,
	val:     [PICK_VAL_MAX]u8,
	val_len: u16,
	stamp:   u64,
}

Picks :: struct {
	entries: [PICKS_MAX]Picks_Entry,
	index:   [INDEX_SLOTS]u16,
	count:   int,
	clock:   u64,
	dirty:   bool,
}

@(private)
picks_put_u16 :: proc(b: []byte, off: int, v: u16) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
}

@(private)
picks_put_u32 :: proc(b: []byte, off: int, v: u32) {
	b[off] = byte(v)
	b[off + 1] = byte(v >> 8)
	b[off + 2] = byte(v >> 16)
	b[off + 3] = byte(v >> 24)
}

@(private)
picks_get_u16 :: proc(b: []byte, off: int) -> u16 {
	return u16(b[off]) | (u16(b[off + 1]) << 8)
}

@(private)
picks_get_u32 :: proc(b: []byte, off: int) -> u32 {
	return u32(b[off]) |
		(u32(b[off + 1]) << 8) |
		(u32(b[off + 2]) << 16) |
		(u32(b[off + 3]) << 24)
}

@(private)
picks_bytes_view :: proc(b: []byte, off, n: int) -> string {
	if n == 0 {
		return ""
	}
	return strings.string_from_ptr(&b[off], n)
}

@(private)
picks_hash :: proc(key: string) -> u32 {
	h := u32(2166136261)
	for i in 0 ..< len(key) {
		h ~= u32(key[i])
		h *= 16777619
	}
	return h
}

@(private)
picks_key_equal :: proc(e: ^Picks_Entry, key: string) -> bool {
	if int(e.key_len) != len(key) {
		return false
	}
	for i in 0 ..< len(key) {
		if e.key[i] != key[i] {
			return false
		}
	}
	return true
}

@(private)
picks_slot_find :: proc(p: ^Picks, key: string) -> (slot: int, entry: int, found: bool) {
	slot = int(picks_hash(key) & u32(INDEX_SLOTS - 1))
	for {
		v := p.index[slot]
		if v == 0 {
			return slot, -1, false
		}
		e := int(v) - 1
		if picks_key_equal(&p.entries[e], key) {
			return slot, e, true
		}
		slot = (slot + 1) & (INDEX_SLOTS - 1)
	}
}

@(private)
picks_index_insert :: proc(p: ^Picks, entry: int) {
	ent := &p.entries[entry]
	key := strings.string_from_ptr(&ent.key[0], int(ent.key_len))
	slot := int(picks_hash(key) & u32(INDEX_SLOTS - 1))
	for p.index[slot] != 0 {
		slot = (slot + 1) & (INDEX_SLOTS - 1)
	}
	p.index[slot] = u16(entry + 1)
}

@(private)
picks_index_remove :: proc(p: ^Picks, key: string) {
	mask := INDEX_SLOTS - 1
	slot := int(picks_hash(key) & u32(mask))
	for {
		v := p.index[slot]
		if v == 0 {
			return
		}
		e := int(v) - 1
		if picks_key_equal(&p.entries[e], key) {
			break
		}
		slot = (slot + 1) & mask
	}
	p.index[slot] = 0
	hole := slot
	next := (slot + 1) & mask
	for p.index[next] != 0 {
		v := p.index[next]
		ent := &p.entries[int(v) - 1]
		ent_key := strings.string_from_ptr(&ent.key[0], int(ent.key_len))
		home := int(picks_hash(ent_key) & u32(mask))
		if ((hole - home) & mask) < ((next - home) & mask) {
			p.index[hole] = v
			p.index[next] = 0
			hole = next
		}
		next = (next + 1) & mask
	}
}

@(private)
picks_next_stamp :: proc(p: ^Picks) -> u64 {
	p.clock += 1
	return p.clock
}

@(private)
picks_lru_entry :: proc(p: ^Picks) -> int {
	best := 0
	best_stamp := p.entries[0].stamp
	for i in 1 ..< p.count {
		if p.entries[i].stamp < best_stamp {
			best = i
			best_stamp = p.entries[i].stamp
		}
	}
	return best
}

@(private)
picks_clear :: proc(p: ^Picks) {
	p.count = 0
	p.clock = 0
	p.dirty = false
	for i in 0 ..< len(p.index) {
		p.index[i] = 0
	}
}

picks_create :: proc(allocator := context.allocator) -> ^Picks {
	raw, err := mem.alloc_bytes_non_zeroed(size_of(Picks), align_of(Picks), allocator)
	if err != .None || len(raw) < size_of(Picks) {
		return nil
	}
	p := (^Picks)(raw_data(raw))
	picks_clear(p)
	return p
}

picks_destroy :: proc(p: ^Picks, allocator := context.allocator) {
	if p == nil {
		return
	}
	free(p, allocator)
}

picks_get :: proc(p: ^Picks, key: string) -> (val: string, ok: bool) {
	if p == nil {
		return "", false
	}
	_, entry, found := picks_slot_find(p, key)
	if !found {
		return "", false
	}
	ent := &p.entries[entry]
	ent.stamp = picks_next_stamp(p)
	p.dirty = true
	val = strings.string_from_ptr(&ent.val[0], int(ent.val_len))
	return val, true
}

picks_put :: proc(p: ^Picks, key, val: string) -> bool {
	if p == nil || len(key) > PICK_KEY_MAX || len(val) > PICK_VAL_MAX {
		return false
	}
	_, entry, found := picks_slot_find(p, key)
	if found {
		ent := &p.entries[entry]
		for i in 0 ..< len(val) {
			ent.val[i] = val[i]
		}
		ent.val_len = u16(len(val))
		ent.stamp = picks_next_stamp(p)
		p.dirty = true
		return true
	}
	e: int
	if p.count < PICKS_MAX {
		e = p.count
		p.count += 1
	} else {
		e = picks_lru_entry(p)
		old := &p.entries[e]
		old_key := strings.string_from_ptr(&old.key[0], int(old.key_len))
		picks_index_remove(p, old_key)
	}
	ent := &p.entries[e]
	for i in 0 ..< len(key) {
		ent.key[i] = key[i]
	}
	ent.key_len = u16(len(key))
	for i in 0 ..< len(val) {
		ent.val[i] = val[i]
	}
	ent.val_len = u16(len(val))
	ent.stamp = picks_next_stamp(p)
	picks_index_insert(p, e)
	p.dirty = true
	return true
}

picks_dirty :: proc(p: ^Picks) -> bool {
	if p == nil {
		return false
	}
	return p.dirty
}

picks_encode :: proc(p: ^Picks, allocator := context.allocator) -> []byte {
	if p == nil {
		return nil
	}
	total := 8 + 4
	for i in 0 ..< p.count {
		ent := &p.entries[i]
		total += 1 + int(ent.key_len) + 2 + int(ent.val_len) + 4
	}
	out := make([]byte, total, allocator)
	if out == nil {
		return nil
	}
	for i in 0 ..< 8 {
		out[i] = PICK_MAGIC[i]
	}
	picks_put_u32(out, 8, u32(p.count))
	off := 12
	for i in 0 ..< p.count {
		ent := &p.entries[i]
		out[off] = byte(ent.key_len)
		off += 1
		for j in 0 ..< int(ent.key_len) {
			out[off + j] = ent.key[j]
		}
		off += int(ent.key_len)
		picks_put_u16(out, off, ent.val_len)
		off += 2
		for j in 0 ..< int(ent.val_len) {
			out[off + j] = ent.val[j]
		}
		off += int(ent.val_len)
		picks_put_u32(out, off, u32(ent.stamp))
		off += 4
	}
	p.dirty = false
	return out
}

@(private)
picks_decode_insert :: proc(p: ^Picks, key, val: string, stamp: u32) -> bool {
	if p.count >= PICKS_MAX {
		return false
	}
	e := p.count
	ent := &p.entries[e]
	for i in 0 ..< len(key) {
		ent.key[i] = key[i]
	}
	ent.key_len = u16(len(key))
	for i in 0 ..< len(val) {
		ent.val[i] = val[i]
	}
	ent.val_len = u16(len(val))
	ent.stamp = u64(stamp)
	p.count += 1
	picks_index_insert(p, e)
	if u64(stamp) > p.clock {
		p.clock = u64(stamp)
	}
	return true
}

picks_decode :: proc(p: ^Picks, data: []byte) -> bool {
	if p == nil {
		return false
	}
	picks_clear(p)
	if len(data) < 12 {
		return false
	}
	for i in 0 ..< 8 {
		if data[i] != u8(PICK_MAGIC[i]) {
			return false
		}
	}
	count_u := picks_get_u32(data, 8)
	if count_u > PICKS_MAX {
		return false
	}
	count := int(count_u)
	off := 12
	for _ in 0 ..< count {
		if off + 1 > len(data) {
			picks_clear(p)
			return false
		}
		key_len := int(data[off])
		off += 1
		if key_len > PICK_KEY_MAX || off + key_len > len(data) {
			picks_clear(p)
			return false
		}
		key := picks_bytes_view(data, off, key_len)
		off += key_len
		if off + 2 > len(data) {
			picks_clear(p)
			return false
		}
		val_len := int(picks_get_u16(data, off))
		off += 2
		if val_len > PICK_VAL_MAX || off + val_len > len(data) {
			picks_clear(p)
			return false
		}
		val := picks_bytes_view(data, off, val_len)
		off += val_len
		if off + 4 > len(data) {
			picks_clear(p)
			return false
		}
		stamp := picks_get_u32(data, off)
		off += 4
		_, _, dup := picks_slot_find(p, key)
		if dup || !picks_decode_insert(p, key, val, stamp) {
			picks_clear(p)
			return false
		}
	}
	if off != len(data) {
		picks_clear(p)
		return false
	}
	p.dirty = false
	return true
}
