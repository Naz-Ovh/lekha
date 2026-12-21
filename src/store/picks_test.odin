package store

import "core:fmt"
import "core:mem"
import "core:testing"

@(test)
test_picks_put_get_round_trip :: proc(t: ^testing.T) {
	p := picks_create()
	defer picks_destroy(p)
	testing.expect_value(t, picks_dirty(p), false)

	testing.expect_value(t, picks_put(p, "ami", "আমি"), true)
	testing.expect_value(t, picks_dirty(p), true)

	val, ok := picks_get(p, "ami")
	testing.expect_value(t, ok, true)
	testing.expect_value(t, val, "আমি")

	_, missing := picks_get(p, "nope")
	testing.expect_value(t, missing, false)

	testing.expect_value(t, picks_put(p, "ami", "আমী"), true)
	val, ok = picks_get(p, "ami")
	testing.expect_value(t, ok, true)
	testing.expect_value(t, val, "আমী")
}

@(test)
test_picks_limits :: proc(t: ^testing.T) {
	p := picks_create()
	defer picks_destroy(p)

	key_max := [PICK_KEY_MAX]byte{}
	for i in 0 ..< len(key_max) {
		key_max[i] = 'k'
	}
	val_max := [PICK_VAL_MAX]byte{}
	for i in 0 ..< len(val_max) {
		val_max[i] = 'v'
	}
	testing.expect_value(t, picks_put(p, string(key_max[:]), string(val_max[:])), true)
	val, ok := picks_get(p, string(key_max[:]))
	testing.expect_value(t, ok, true)
	testing.expect_value(t, len(val), PICK_VAL_MAX)

	long_key := [PICK_KEY_MAX + 1]byte{}
	for i in 0 ..< len(long_key) {
		long_key[i] = 'x'
	}
	testing.expect_value(t, picks_put(p, string(long_key[:]), "v"), false)

	long_val := [PICK_VAL_MAX + 1]byte{}
	testing.expect_value(t, picks_put(p, "k2", string(long_val[:])), false)
	_, ok = picks_get(p, "k2")
	testing.expect_value(t, ok, false)
}

@(test)
test_picks_lru_eviction :: proc(t: ^testing.T) {
	p := picks_create()
	defer picks_destroy(p)

	buf: [32]byte
	for i in 0 ..< PICKS_MAX {
		key := fmt.bprintf(buf[:], "k%d", i)
		if !testing.expectf(t, picks_put(p, key, "v"), "put failed at %d", i) {
			return
		}
	}
	key := fmt.bprintf(buf[:], "k%d", PICKS_MAX)
	testing.expect_value(t, picks_put(p, key, "v"), true)

	_, ok := picks_get(p, "k0")
	testing.expect_value(t, ok, false)
	_, ok = picks_get(p, "k1")
	testing.expect_value(t, ok, true)
	_, ok = picks_get(p, key)
	testing.expect_value(t, ok, true)

	// Refresh k1 so k2 becomes the least recently used entry.
	_, ok = picks_get(p, "k1")
	testing.expect_value(t, ok, true)
	next_key := fmt.bprintf(buf[:], "k%d", PICKS_MAX + 1)
	testing.expect_value(t, picks_put(p, next_key, "v"), true)
	_, ok = picks_get(p, "k2")
	testing.expect_value(t, ok, false)
	_, ok = picks_get(p, "k1")
	testing.expect_value(t, ok, true)
}

@(test)
test_picks_encode_decode :: proc(t: ^testing.T) {
	p := picks_create()
	defer picks_destroy(p)
	testing.expect_value(t, picks_put(p, "nodir", "নদীর"), true)
	testing.expect_value(t, picks_put(p, "ami", "আমি"), true)
	testing.expect_value(t, picks_put(p, "", ""), true)
	testing.expect_value(t, picks_put(p, "bin", "a\x00b"), true)
	testing.expect_value(t, picks_dirty(p), true)

	encoded := picks_encode(p)
	defer delete(encoded)
	testing.expect(t, len(encoded) > 12)
	testing.expect_value(t, picks_dirty(p), false)

	q := picks_create()
	defer picks_destroy(q)
	testing.expect_value(t, picks_decode(q, encoded), true)
	testing.expect_value(t, picks_dirty(q), false)

	val, ok := picks_get(q, "nodir")
	testing.expect_value(t, ok, true)
	testing.expect_value(t, val, "নদীর")
	val, ok = picks_get(q, "ami")
	testing.expect_value(t, ok, true)
	testing.expect_value(t, val, "আমি")
	val, ok = picks_get(q, "bin")
	testing.expect_value(t, ok, true)
	testing.expect_value(t, val, "a\x00b")
	val, ok = picks_get(q, "")
	testing.expect_value(t, ok, true)
	testing.expect_value(t, val, "")

	r := picks_create()
	defer picks_destroy(r)
	empty := picks_encode(r)
	defer delete(empty)
	testing.expect_value(t, len(empty), 12)
	testing.expect_value(t, picks_decode(q, empty), true)
	_, ok = picks_get(q, "nodir")
	testing.expect_value(t, ok, false)
}

@(test)
test_picks_decode_truncated_and_malformed :: proc(t: ^testing.T) {
	p := picks_create()
	defer picks_destroy(p)
	testing.expect_value(t, picks_put(p, "a", "1"), true)
	testing.expect_value(t, picks_put(p, "bb", "22"), true)
	testing.expect_value(t, picks_put(p, "ccc", "333"), true)
	encoded := picks_encode(p)
	defer delete(encoded)

	q := picks_create()
	defer picks_destroy(q)
	testing.expect_value(t, picks_put(q, "stale", "x"), true)

	for i in 0 ..< len(encoded) {
		if !testing.expectf(t, !picks_decode(q, encoded[:i]), "truncated blob of %d bytes decoded", i) {
			return
		}
		testing.expect_value(t, picks_dirty(q), false)
		_, ok := picks_get(q, "stale")
		testing.expect_value(t, ok, false)
	}

	bad_magic := make([]byte, len(encoded))
	defer delete(bad_magic)
	copy(bad_magic, encoded)
	bad_magic[0] = 'X'
	testing.expect_value(t, picks_decode(q, bad_magic), false)

	trailing := make([]byte, len(encoded) + 1)
	defer delete(trailing)
	copy(trailing, encoded)
	testing.expect_value(t, picks_decode(q, trailing), false)

	testing.expect_value(t, picks_decode(q, encoded), true)
}

@(test)
test_picks_no_allocations_in_get_put :: proc(t: ^testing.T) {
	p := picks_create()
	defer picks_destroy(p)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)

	old_allocator := context.allocator
	context.allocator = mem.tracking_allocator(&track)
	before_count := track.total_allocation_count
	before_memory := track.current_memory_allocated

	put_ok := picks_put(p, "key", "value")
	val, get_ok := picks_get(p, "key")
	_, _ = picks_get(p, "missing")

	after_count := track.total_allocation_count
	after_memory := track.current_memory_allocated
	context.allocator = old_allocator

	testing.expect_value(t, put_ok, true)
	testing.expect_value(t, get_ok, true)
	testing.expect_value(t, val, "value")
	testing.expect_value(t, after_count, before_count)
	testing.expect_value(t, after_memory, before_memory)
}
