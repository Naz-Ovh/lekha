#+build linux

// Per-stage zero-allocation micro-benchmarks for Lekha's hot paths.
package main

import "core:fmt"
import "core:mem"
import "core:slice"
import "core:time"
import "lekha:engine/dict"
import "lekha:engine/fixed"
import "lekha:engine/phonetic"
import "lekha:engine/search"
import "lekha:store"

@(private)
PHONETIC_MIN_OPS :: 50_000
@(private)
PROBHAT_OPS :: 100_000
@(private)
PICKS_SEED_COUNT :: 1_000
@(private)
PICKS_GET_OPS :: 100_000
@(private)
PICKS_PUT_OPS :: 10_000

@(private)
Stage_Stats :: struct {
	ops:          int,
	wall_ms:      f64,
	avg_ns:       f64,
	p50_us:       f64,
	p95_us:       f64,
	p99_us:       f64,
	max_us:       f64,
	ops_per_sec:  f64,
	slowest_word: string,
	allocs:       i64,
}

@(private)
compute_stats :: proc(durs: []time.Duration, wall: time.Duration, slowest: string, allocs: i64) -> Stage_Stats {
	n := len(durs)
	if n == 0 {
		return Stage_Stats{allocs = allocs}
	}
	slice.sort(durs)
	wall_ms := time.duration_milliseconds(wall)
	avg_ns := 0.0
	ops_per_sec := 0.0
	if wall > 0 {
		avg_ns = f64(wall) / f64(n)
		ops_per_sec = f64(n) / time.duration_seconds(wall)
	}
	return Stage_Stats{
		ops          = n,
		wall_ms      = wall_ms,
		avg_ns       = avg_ns,
		p50_us       = time.duration_microseconds(durs[((n - 1) * 50) / 100]),
		p95_us       = time.duration_microseconds(durs[((n - 1) * 95) / 100]),
		p99_us       = time.duration_microseconds(durs[((n - 1) * 99) / 100]),
		max_us       = time.duration_microseconds(durs[n - 1]),
		ops_per_sec  = ops_per_sec,
		slowest_word = slowest,
		allocs       = allocs,
	}
}

@(private)
print_stage :: proc(name: string, st: Stage_Stats) {
	fmt.printf("  %-18s: %6d ops | avg %7.2f us | p50 %6.2f | p95 %6.2f | p99 %6.2f | max %7.2f us | %9.0f/s | allocs=%d\n",
		name, st.ops, st.avg_ns / 1000.0, st.p50_us, st.p95_us, st.p99_us, st.max_us, st.ops_per_sec, st.allocs)
	if len(st.slowest_word) > 0 {
		fmt.printf("    slowest         : %q (%.2f us)\n", st.slowest_word, st.max_us)
	}
}

// Measures phonetic.convert across corpus words (>= 50k ops).
@(private)
bench_phonetic :: proc(words: []string) -> (st: Stage_Stats, ok: bool) {
	rounds := (PHONETIC_MIN_OPS + len(words) - 1) / len(words)
	total := rounds * len(words)
	durs, derr := make([]time.Duration, total)
	if derr != .None {
		fmt.eprintf("bench: phonetic alloc durations: %v\n", derr)
		return {}, false
	}
	defer delete(durs)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	saved_a, saved_t := context.allocator, context.temp_allocator
	tracked := mem.tracking_allocator(&track)
	context.allocator, context.temp_allocator = tracked, tracked
	defer {
		context.allocator, context.temp_allocator = saved_a, saved_t
	}

	out: [256]byte
	max_d: time.Duration
	slowest := ""
	idx := 0
	t_all := time.tick_now()
	for _ in 0 ..< rounds {
		for w in words {
			t0 := time.tick_now()
			_, _ = phonetic.convert(w, out[:])
			d := time.tick_diff(t0, time.tick_now())
			durs[idx] = d
			if d > max_d {
				max_d = d
				slowest = w
			}
			idx += 1
		}
	}
	wall := time.tick_diff(t_all, time.tick_now())
	return compute_stats(durs[:idx], wall, slowest, track.total_allocation_count), true
}

// Measures fixed.probhat_lookup across mixed ASCII, punctuation, keypad, and AltGr keys.
@(private)
bench_probhat :: proc(m: dict.Str_Map) -> (avg_ns: f64, ops_per_sec: f64, allocs: i64) {
	Probe :: struct {
		keysym: u32,
		altgr:  bool,
	}
	probes := [?]Probe{
		{'a', false}, {'A', false}, {'k', false}, {'K', false}, {'o', false}, {'O', false},
		{'0', false}, {'5', false}, {'9', false}, {';', false}, {'&', false}, {'\\', false},
		{'0', true},  {'a', true},  {'A', true},  {'&', true},
		{0xffb0, false}, {0xffb5, false}, {0xffab, false}, {0xff51, false},
	}

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	saved_a, saved_t := context.allocator, context.temp_allocator
	tracked := mem.tracking_allocator(&track)
	context.allocator, context.temp_allocator = tracked, tracked
	defer {
		context.allocator, context.temp_allocator = saved_a, saved_t
	}

	sink := 0
	t0 := time.tick_now()
	for i in 0 ..< PROBHAT_OPS {
		p := probes[i % len(probes)]
		txt, found := fixed.probhat_lookup(m, p.keysym, p.altgr)
		if found {
			sink += len(txt)
		}
	}
	wall := time.tick_diff(t0, time.tick_now())
	if sink < 0 {
		fmt.println(sink)
	}
	if wall > 0 {
		avg_ns = f64(wall) / f64(PROBHAT_OPS)
		ops_per_sec = f64(PROBHAT_OPS) / time.duration_seconds(wall)
	}
	return avg_ns, ops_per_sec, track.total_allocation_count
}

// Measures search.walker_run + search.walker_word across every corpus word.
@(private)
bench_walker :: proc(b: ^dict.Blob, words: []string) -> (st: Stage_Stats, ok: bool) {
	w, werr := new(search.Walker)
	if werr != .None || w == nil {
		fmt.eprintf("bench: allocate Walker: %v\n", werr)
		return {}, false
	}
	defer free(w)

	durs, derr := make([]time.Duration, len(words))
	if derr != .None {
		fmt.eprintf("bench: walker alloc durations: %v\n", derr)
		return {}, false
	}
	defer delete(durs)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	saved_a, saved_t := context.allocator, context.temp_allocator
	tracked := mem.tracking_allocator(&track)
	context.allocator, context.temp_allocator = tracked, tracked
	defer {
		context.allocator, context.temp_allocator = saved_a, saved_t
	}

	word_buf: [search.MAX_WORD_BYTES]byte
	max_d: time.Duration
	slowest := ""
	t_all := time.tick_now()
	for word, idx in words {
		t0 := time.tick_now()
		wc, _ := search.walker_run(w, b, word)
		for i in 0 ..< wc {
			_, _ = search.walker_word(w, i, word_buf[:])
		}
		d := time.tick_diff(t0, time.tick_now())
		durs[idx] = d
		if d > max_d {
			max_d = d
			slowest = word
		}
	}
	wall := time.tick_diff(t_all, time.tick_now())
	return compute_stats(durs, wall, slowest, track.total_allocation_count), true
}

// Measures full search.suggest across every corpus word.
@(private)
bench_suggest :: proc(b: ^dict.Blob, words: []string) -> (st: Stage_Stats, ok: bool) {
	sug := search.suggester_create(b)
	if sug == nil {
		fmt.eprintln("bench: suggester_create failed")
		return {}, false
	}
	defer search.suggester_destroy(sug)

	durs, derr := make([]time.Duration, len(words))
	if derr != .None {
		fmt.eprintf("bench: suggest alloc durations: %v\n", derr)
		return {}, false
	}
	defer delete(durs)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	saved_a, saved_t := context.allocator, context.temp_allocator
	tracked := mem.tracking_allocator(&track)
	context.allocator, context.temp_allocator = tracked, tracked
	defer {
		context.allocator, context.temp_allocator = saved_a, saved_t
	}

	opts := search.Options{max_candidates = 10, show_english = true, autocorrect = true}
	max_d: time.Duration
	slowest := ""
	t_all := time.tick_now()
	for word, idx in words {
		t0 := time.tick_now()
		_ = search.suggest(sug, word, "", opts)
		d := time.tick_diff(t0, time.tick_now())
		durs[idx] = d
		if d > max_d {
			max_d = d
			slowest = word
		}
	}
	wall := time.tick_diff(t_all, time.tick_now())
	return compute_stats(durs, wall, slowest, track.total_allocation_count), true
}

// Measures store.picks_get hits, misses, and store.picks_put updates after seeding 1k entries.
@(private)
bench_picks :: proc(p: ^store.Picks, words: []string) -> (hit_ns, miss_ns, put_ns: f64, allocs: i64) {
	seed_n := min(PICKS_SEED_COUNT, len(words))
	for i in 0 ..< seed_n {
		_ = store.picks_put(p, words[i], "বাংলা")
	}

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	saved_a, saved_t := context.allocator, context.temp_allocator
	tracked := mem.tracking_allocator(&track)
	context.allocator, context.temp_allocator = tracked, tracked
	defer {
		context.allocator, context.temp_allocator = saved_a, saved_t
	}

	sink := 0
	t_hit := time.tick_now()
	for i in 0 ..< PICKS_GET_OPS {
		v, ok := store.picks_get(p, words[i % seed_n])
		if ok {
			sink += len(v)
		}
	}
	hit_wall := time.tick_diff(t_hit, time.tick_now())

	t_miss := time.tick_now()
	for _ in 0 ..< PICKS_GET_OPS {
		v, ok := store.picks_get(p, "zzzznotpresentkey")
		if ok {
			sink += len(v)
		}
	}
	miss_wall := time.tick_diff(t_miss, time.tick_now())

	t_put := time.tick_now()
	for i in 0 ..< PICKS_PUT_OPS {
		_ = store.picks_put(p, words[i % seed_n], "নদী")
	}
	put_wall := time.tick_diff(t_put, time.tick_now())

	if sink < 0 {
		fmt.println(sink)
	}
	hit_ns = f64(hit_wall) / f64(PICKS_GET_OPS)
	miss_ns = f64(miss_wall) / f64(PICKS_GET_OPS)
	put_ns = f64(put_wall) / f64(PICKS_PUT_OPS)
	return hit_ns, miss_ns, put_ns, track.total_allocation_count
}

// Runs all per-stage micro-benchmarks and prints the results.
@(private, require_results)
run_micro_benchmarks :: proc(b: ^dict.Blob, words: []string) -> bool {
	fmt.println("\n=== Stage Micro-Benchmarks ===")

	ph, ph_ok := bench_phonetic(words)
	if !ph_ok {
		return false
	}
	print_stage("phonetic.convert", ph)

	pb_ns, pb_ops, pb_allocs := bench_probhat(b.probhat)
	fmt.printf("  %-18s: %6d ops | avg %7.1f ns | %9.0f/s | allocs=%d\n",
		"probhat_lookup", PROBHAT_OPS, pb_ns, pb_ops, pb_allocs)

	wk, wk_ok := bench_walker(b, words)
	if !wk_ok {
		return false
	}
	print_stage("walker_run+words", wk)

	sg, sg_ok := bench_suggest(b, words)
	if !sg_ok {
		return false
	}
	print_stage("search.suggest", sg)

	pk := store.picks_create()
	if pk == nil {
		fmt.eprintln("bench: picks_create for micro failed")
		return false
	}
	defer store.picks_destroy(pk)
	hit_ns, miss_ns, put_ns, pk_allocs := bench_picks(pk, words)
	fmt.printf("  %-18s: hit %6.1f ns | miss %6.1f ns | put %6.1f ns | allocs=%d\n",
		"store.picks (1k)", hit_ns, miss_ns, put_ns, pk_allocs)
	return true
}
