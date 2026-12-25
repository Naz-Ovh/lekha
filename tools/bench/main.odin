#+build linux

// Measures startup, idle/peak memory, CPU usage, per-stage lookup timings, and end-to-end key replay.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "lekha:engine/dict"
import "lekha:engine/session"
import "lekha:store"

@(private)
BUDGET_P99_MS :: 1.0
@(private)
BUDGET_STARTUP_MS :: 50.0
@(private)
BUDGET_IDLE_RSS_MB :: 8.0
@(private)
BUDGET_PEAK_RSS_MB :: 12.0
@(private)
BUDGET_ALLOCS :: i64(0)

@(private)
Mem_Stats :: struct {
	vm_rss_mb:   f64,
	vm_hwm_mb:   f64,
	rss_anon_mb: f64,
	rss_file_mb: f64,
}

@(private)
Replay_Result :: struct {
	count:        int,
	allocs:       i64,
	alloc_bytes:  i64,
	wall_ms:      f64,
	user_cpu_ms:  f64,
	sys_cpu_ms:   f64,
	slowest_word: string,
	slowest_key:  u32,
	slowest_dur:  time.Duration,
}

main :: proc() {
	if !run_bench() {
		os.exit(1)
	}
}

@(private, require_results)
run_bench :: proc() -> bool {
	opts := session.Options{
		layout         = .Avro,
		max_candidates = 10,
		show_english   = true,
		autocorrect    = true,
		remember_picks = true,
	}

	// Measure startup and idle memory BEFORE allocating benchmark corpus or durations.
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

	idle_mem, idle_ok := read_mem_stats()
	if !idle_ok {
		return false
	}

	corpus, cok := corpus_build()
	if !cok {
		return false
	}
	if len(corpus.words) == 0 {
		corpus_destroy(&corpus)
		fmt.eprintln("bench: corpus is empty")
		return false
	}

	startup_ms := time.duration_milliseconds(startup_dur)
	fmt.println("=== Lekha Benchmark ===")
	fmt.printf("corpus words : %d\n", len(corpus.words))
	fmt.printf("startup      : %.3f ms (budget < %.1f ms)\n", startup_ms, BUDGET_STARTUP_MS)
	fmt.printf("idle memory  : VmRSS %.2f MB (budget <= %.1f MB) | RssAnon %.2f MB | RssFile %.2f MB | VmHWM %.2f MB\n",
		idle_mem.vm_rss_mb, BUDGET_IDLE_RSS_MB, idle_mem.rss_anon_mb, idle_mem.rss_file_mb, idle_mem.vm_hwm_mb)
	fmt.printf("struct sizes : Picks=%d KB | Session=%d KB\n", size_of(store.Picks) / 1024, size_of(session.Session) / 1024)

	if !run_micro_benchmarks(&blob, corpus.words[:]) {
		corpus_destroy(&corpus)
		return false
	}

	total_keys := 0
	for w in corpus.words {
		total_keys += len(w) + 2
	}
	durations, derr := make([]time.Duration, total_keys)
	if derr != .None {
		corpus_destroy(&corpus)
		fmt.eprintf("bench: allocate durations (%d): %v\n", total_keys, derr)
		return false
	}

	res := replay_corpus(s, corpus.words[:], durations)
	work_mem, work_ok := read_mem_stats()
	if !work_ok {
		delete(durations)
		corpus_destroy(&corpus)
		return false
	}

	slice.sort(durations[:res.count])
	p50 := durations[((res.count - 1) * 50) / 100]
	p95 := durations[((res.count - 1) * 95) / 100]
	p99 := durations[((res.count - 1) * 99) / 100]
	max_d := durations[res.count - 1]
	p99_ms := time.duration_milliseconds(p99)

	slowest_word_copy := strings.clone(res.slowest_word)
	defer delete(slowest_word_copy)
	delete(durations)
	corpus_destroy(&corpus)

	steady_mem, steady_ok := read_mem_stats()
	if !steady_ok {
		return false
	}

	cpu_ms := res.user_cpu_ms + res.sys_cpu_ms
	cpu_pct := 0.0
	keys_per_sec := 0.0
	if res.wall_ms > 0 {
		cpu_pct = (cpu_ms / res.wall_ms) * 100.0
		keys_per_sec = f64(res.count) / (res.wall_ms / 1000.0)
	}

	fmt.println("\n=== End-to-End session_key Replay ===")
	fmt.printf("keys replayed: %d (%.0f keys/s)\n", res.count, keys_per_sec)
	fmt.printf("wall time    : %.2f ms\n", res.wall_ms)
	fmt.printf("CPU time     : %.2f ms (user %.2f ms + sys %.2f ms, %.1f%% CPU)\n", cpu_ms, res.user_cpu_ms, res.sys_cpu_ms, cpu_pct)
	fmt.printf("p50 / key    : %.2f us (%.4f ms)\n", time.duration_microseconds(p50), time.duration_milliseconds(p50))
	fmt.printf("p95 / key    : %.2f us (%.4f ms)\n", time.duration_microseconds(p95), time.duration_milliseconds(p95))
	fmt.printf("p99 / key    : %.2f us (%.4f ms) (budget < %.1f ms)\n", time.duration_microseconds(p99), p99_ms, BUDGET_P99_MS)
	fmt.printf("max / key    : %.2f us (%.4f ms) on word=%q key=0x%x\n",
		time.duration_microseconds(max_d), time.duration_milliseconds(max_d), slowest_word_copy, res.slowest_key)
	fmt.printf("allocs       : %d (%d bytes)\n", res.allocs, res.alloc_bytes)
	fmt.printf("working mem  : VmRSS %.2f MB | RssAnon %.2f MB | RssFile %.2f MB | VmHWM %.2f MB\n",
		work_mem.vm_rss_mb, work_mem.rss_anon_mb, work_mem.rss_file_mb, work_mem.vm_hwm_mb)
	fmt.printf("steady mem   : VmRSS %.2f MB | RssAnon %.2f MB | RssFile %.2f MB | VmHWM %.2f MB (peak budget <= %.1f MB)\n",
		steady_mem.vm_rss_mb, steady_mem.rss_anon_mb, steady_mem.rss_file_mb, steady_mem.vm_hwm_mb, BUDGET_PEAK_RSS_MB)

	return check_budgets(startup_ms, p99_ms, res.allocs, idle_mem.vm_rss_mb, steady_mem.vm_hwm_mb)
}

@(private)
time_val_diff_ms :: proc(before, after: linux.Time_Val) -> f64 {
	sec := f64(after.seconds - before.seconds)
	usec := f64(after.microseconds - before.microseconds)
	return sec * 1000.0 + usec / 1000.0
}

@(private)
replay_corpus :: proc(s: ^session.Session, words: []string, durations: []time.Duration) -> Replay_Result {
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

	ru_before, ru_after: linux.RUsage
	_ = linux.getrusage(.SELF, &ru_before)
	t_wall := time.tick_now()

	idx := 0
	slowest_dur: time.Duration
	slowest_word := ""
	slowest_key: u32
	for w in words {
		for i in 0 ..< len(w) {
			ks := u32(w[i])
			t0 := time.tick_now()
			_ = session.session_key(s, session.Key{keysym = ks, pressed = true})
			d := time.tick_diff(t0, time.tick_now())
			durations[idx] = d
			if d > slowest_dur {
				slowest_dur = d
				slowest_word = w
				slowest_key = ks
			}
			idx += 1
		}
		t_r := time.tick_now()
		_ = session.session_key(s, session.Key{keysym = session.KEY_RIGHT, pressed = true})
		d_r := time.tick_diff(t_r, time.tick_now())
		durations[idx] = d_r
		if d_r > slowest_dur {
			slowest_dur = d_r
			slowest_word = w
			slowest_key = session.KEY_RIGHT
		}
		idx += 1

		t_s := time.tick_now()
		_ = session.session_key(s, session.Key{keysym = session.KEY_SPACE, pressed = true})
		d_s := time.tick_diff(t_s, time.tick_now())
		durations[idx] = d_s
		if d_s > slowest_dur {
			slowest_dur = d_s
			slowest_word = w
			slowest_key = session.KEY_SPACE
		}
		idx += 1
	}

	wall_dur := time.tick_diff(t_wall, time.tick_now())
	_ = linux.getrusage(.SELF, &ru_after)

	return Replay_Result{
		count        = idx,
		allocs       = track.total_allocation_count,
		alloc_bytes  = track.total_memory_allocated,
		wall_ms      = time.duration_milliseconds(wall_dur),
		user_cpu_ms  = time_val_diff_ms(ru_before.utime, ru_after.utime),
		sys_cpu_ms   = time_val_diff_ms(ru_before.stime, ru_after.stime),
		slowest_word = slowest_word,
		slowest_key  = slowest_key,
		slowest_dur  = slowest_dur,
	}
}

@(private)
parse_status_kb :: proc(line, prefix: string) -> (mb: f64, matched: bool) {
	if !strings.has_prefix(line, prefix) {
		return 0, false
	}
	rest := strings.trim_space(line[len(prefix):])
	sp := strings.index_any(rest, " \t")
	num := rest
	if sp >= 0 {
		num = rest[:sp]
	}
	kb, pok := strconv.parse_u64(num)
	if !pok {
		return 0, false
	}
	return f64(kb) / 1024.0, true
}

@(private, require_results)
read_mem_stats :: proc(allocator := context.allocator) -> (st: Mem_Stats, ok: bool) {
	raw, err := os.read_entire_file("/proc/self/status", allocator)
	if err != nil {
		fmt.eprintf("bench: read /proc/self/status: %s\n", err)
		return {}, false
	}
	defer delete(raw, allocator)

	found_rss := false
	text := string(raw)
	for line in strings.split_lines_iterator(&text) {
		if v, m := parse_status_kb(line, "VmRSS:"); m {
			st.vm_rss_mb = v
			found_rss = true
			continue
		}
		if v, m := parse_status_kb(line, "VmHWM:"); m {
			st.vm_hwm_mb = v
			continue
		}
		if v, m := parse_status_kb(line, "RssAnon:"); m {
			st.rss_anon_mb = v
			continue
		}
		if v, m := parse_status_kb(line, "RssFile:"); m {
			st.rss_file_mb = v
		}
	}
	if !found_rss {
		fmt.eprintln("bench: VmRSS not found in /proc/self/status")
		return {}, false
	}
	return st, true
}

@(private, require_results)
check_budgets :: proc(startup_ms, p99_ms: f64, allocs: i64, idle_rss_mb, peak_hwm_mb: f64) -> bool {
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
	if idle_rss_mb > BUDGET_IDLE_RSS_MB {
		fmt.eprintf("FAIL: idle VmRSS %.2f MB > %.1f MB\n", idle_rss_mb, BUDGET_IDLE_RSS_MB)
		ok = false
	}
	if peak_hwm_mb > BUDGET_PEAK_RSS_MB {
		fmt.eprintf("FAIL: peak VmHWM %.2f MB > %.1f MB\n", peak_hwm_mb, BUDGET_PEAK_RSS_MB)
		ok = false
	}
	return ok
}
