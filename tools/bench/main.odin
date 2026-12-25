// Measures startup, key latency, post-startup allocations, and RSS against PLAN §1 budgets.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import "lekha:engine/dict"
import "lekha:engine/session"
import "lekha:store"

@(private)
BUDGET_P99_MS :: 1.0
@(private)
BUDGET_STARTUP_MS :: 50.0
@(private)
BUDGET_RSS_MB :: 20.0
@(private)
BUDGET_ALLOCS :: i64(0)

main :: proc() {
	if !run_bench() {
		os.exit(1)
	}
}

@(private, require_results)
run_bench :: proc() -> bool {
	corpus, cok := corpus_build()
	if !cok {
		return false
	}
	defer corpus_destroy(&corpus)

	if len(corpus.words) == 0 {
		fmt.eprintln("bench: corpus is empty")
		return false
	}

	total_keys := 0
	for w in corpus.words {
		total_keys += len(w) + 2
	}
	durations, derr := make([]time.Duration, total_keys)
	if derr != .None {
		fmt.eprintf("bench: allocate durations (%d): %v\n", total_keys, derr)
		return false
	}
	defer delete(durations)

	opts := session.Options{
		layout         = .Avro,
		max_candidates = 10,
		show_english   = true,
		autocorrect    = true,
		remember_picks = true,
	}

	t_start := time.tick_now()
	blob, berr := dict.blob_open(dict.EMBEDDED)
	if berr != .None {
		fmt.eprintf("bench: blob_open failed: %v\n", berr)
		return false
	}
	picks := store.picks_create()
	if picks == nil {
		fmt.eprintln("bench: picks_create failed")
		return false
	}
	s := session.session_create(&blob, picks, opts)
	if s == nil {
		store.picks_destroy(picks)
		fmt.eprintln("bench: session_create failed")
		return false
	}
	startup_dur := time.tick_diff(t_start, time.tick_now())
	defer store.picks_destroy(picks)
	defer session.session_destroy(s)

	key_count, allocs, alloc_bytes := replay_corpus(s, corpus.words[:], durations)
	rss_mb, rss_ok := read_vm_rss_mb()
	if !rss_ok {
		return false
	}

	slice.sort(durations[:key_count])
	p50 := durations[((key_count - 1) * 50) / 100]
	p99 := durations[((key_count - 1) * 99) / 100]
	max_d := durations[key_count - 1]

	startup_ms := time.duration_milliseconds(startup_dur)
	p50_us := time.duration_microseconds(p50)
	p99_us := time.duration_microseconds(p99)
	max_us := time.duration_microseconds(max_d)
	p99_ms := time.duration_milliseconds(p99)

	fmt.printf("corpus words : %d\n", len(corpus.words))
	fmt.printf("keys replayed: %d\n", key_count)
	fmt.printf("startup      : %.3f ms\n", startup_ms)
	fmt.printf("p50 / key    : %.2f us (%.4f ms)\n", p50_us, time.duration_milliseconds(p50))
	fmt.printf("p99 / key    : %.2f us (%.4f ms)\n", p99_us, p99_ms)
	fmt.printf("max / key    : %.2f us (%.4f ms)\n", max_us, time.duration_milliseconds(max_d))
	fmt.printf("allocs       : %d (%d bytes)\n", allocs, alloc_bytes)
	fmt.printf("VmRSS        : %.2f MB\n", rss_mb)

	return check_budgets(startup_ms, p99_ms, allocs, rss_mb)
}

@(private)
replay_corpus :: proc(s: ^session.Session, words: []string, durations: []time.Duration) -> (count: int, allocs: i64, alloc_bytes: i64) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator, context.allocator)
	defer mem.tracking_allocator_destroy(&track)

	saved_alloc := context.allocator
	saved_temp := context.temp_allocator
	tracked := mem.tracking_allocator(&track)
	context.allocator = tracked
	context.temp_allocator = tracked
	defer {
		context.allocator = saved_alloc
		context.temp_allocator = saved_temp
	}

	idx := 0
	for w in words {
		for i in 0 ..< len(w) {
			t0 := time.tick_now()
			_ = session.session_key(s, session.Key{keysym = u32(w[i]), pressed = true})
			durations[idx] = time.tick_diff(t0, time.tick_now())
			idx += 1
		}
		t_r := time.tick_now()
		_ = session.session_key(s, session.Key{keysym = session.KEY_RIGHT, pressed = true})
		durations[idx] = time.tick_diff(t_r, time.tick_now())
		idx += 1

		t_s := time.tick_now()
		_ = session.session_key(s, session.Key{keysym = session.KEY_SPACE, pressed = true})
		durations[idx] = time.tick_diff(t_s, time.tick_now())
		idx += 1
	}
	return idx, track.total_allocation_count, track.total_memory_allocated
}

@(private, require_results)
read_vm_rss_mb :: proc(allocator := context.allocator) -> (mb: f64, ok: bool) {
	raw, err := os.read_entire_file("/proc/self/status", allocator)
	if err != nil {
		fmt.eprintf("bench: read /proc/self/status: %s\n", err)
		return 0, false
	}
	defer delete(raw, allocator)

	text := string(raw)
	for line in strings.split_lines_iterator(&text) {
		if !strings.has_prefix(line, "VmRSS:") {
			continue
		}
		rest := strings.trim_space(line[len("VmRSS:"):])
		sp := strings.index_any(rest, " \t")
		num := rest
		if sp >= 0 {
			num = rest[:sp]
		}
		kb, pok := strconv.parse_u64(num)
		if !pok {
			fmt.eprintf("bench: parse VmRSS value %q failed\n", num)
			return 0, false
		}
		return f64(kb) / 1024.0, true
	}
	fmt.eprintln("bench: VmRSS not found in /proc/self/status")
	return 0, false
}

@(private, require_results)
check_budgets :: proc(startup_ms, p99_ms: f64, allocs: i64, rss_mb: f64) -> bool {
	ok := true
	if p99_ms >= BUDGET_P99_MS {
		fmt.eprintf("FAIL: p99 %.4f ms >= %.1f ms\n", p99_ms, BUDGET_P99_MS)
		ok = false
	}
	if allocs > BUDGET_ALLOCS {
		fmt.eprintf("FAIL: post-startup allocations %d > %d\n", allocs, BUDGET_ALLOCS)
		ok = false
	}
	if startup_ms >= BUDGET_STARTUP_MS {
		fmt.eprintf("FAIL: startup %.3f ms >= %.1f ms\n", startup_ms, BUDGET_STARTUP_MS)
		ok = false
	}
	if rss_mb > BUDGET_RSS_MB {
		fmt.eprintf("FAIL: VmRSS %.2f MB > %.1f MB\n", rss_mb, BUDGET_RSS_MB)
		ok = false
	}
	return ok
}
