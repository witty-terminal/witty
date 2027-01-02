module witty_bench

import time

// GcStats captures a point-in-time GC snapshot for allocation audits.
pub struct GcStats {
pub:
	gc_no       u64
	heap_bytes  u64
	free_bytes  u64
	total_bytes u64
}

// GcDelta reports GC activity across a benchmark run.
pub struct GcDelta {
pub:
	before          GcStats
	after           GcStats
	gc_cycles       u64
	allocated_bytes u64
	heap_growth     i64
}

// gc_stats_snapshot reads current GC counters without allocating heap objects.
pub fn gc_stats_snapshot() GcStats {
	usage := gc_heap_usage()
	mut gc_no := u64(0)
	$if gcboehm ? {
		gc_no = u64(C.GC_get_gc_no())
	}
	return GcStats{
		gc_no:       gc_no
		heap_bytes:  u64(usage.heap_size)
		free_bytes:  u64(usage.free_bytes)
		total_bytes: u64(usage.total_bytes)
	}
}

// BenchmarkStepFn is one measured invocation of a benchmark implementation.
pub type BenchmarkStepFn = fn (voidptr) !

// BenchmarkSetupFn prepares a benchmark before timing begins.
pub type BenchmarkSetupFn = fn (voidptr) !

// BenchmarkTeardownFn releases state after timing ends, including on failure.
pub type BenchmarkTeardownFn = fn (voidptr)

// VTable contains the implementation callbacks for a Benchmark. It is the V
// translation of Benchmark.VTable; V function aliases replace Zig's typed
// anyopaque function pointers.
pub struct VTable {
pub:
	step_fn     BenchmarkStepFn @[required]
	setup_fn    ?BenchmarkSetupFn
	teardown_fn ?BenchmarkTeardownFn
}

// Run the benchmark exactly once.
pub struct RunModeOnce {}

// Run the benchmark for a fixed duration in nanoseconds. This will not
// interrupt a running step, matching Benchmark.RunMode.duration.
pub struct RunModeDuration {
pub:
	nanoseconds u64
}

// RunMode determines how long a benchmark runs. Only duration carries the
// nanosecond payload, exactly as in Ghostty's tagged union.
pub type RunMode = RunModeOnce | RunModeDuration

// RunResult reports the number of completed steps and elapsed nanoseconds.
pub struct RunResult {
pub mut:
	iterations u32
	duration   u64
}

// Benchmark is a type-erased benchmark implementation and its callback table.
pub struct Benchmark {
pub:
	ptr    voidptr
	vtable VTable
}

// BenchmarkSignpost is populated only on Darwin. The platform-specific files
// turn it into the same Instruments interval used by Ghostty.
struct BenchmarkSignpost {
mut:
	log    voidptr
	id     u64
	active bool
}

// init creates a benchmark from an implementation pointer and callback table.
// Zig enforces the pointer-to-struct requirement at comptime; V's voidptr loses
// that type metadata, so the translated boundary can only reject null.
pub fn Benchmark.init(pointer voidptr, vtable VTable) Benchmark {
	if isnil(pointer) {
		panic('benchmark implementation pointer must not be nil')
	}
	return Benchmark{
		ptr:    pointer
		vtable: vtable
	}
}

// run executes setup once, times one or more steps, and always tears down after
// successful setup. Callback failures are normalized to BenchmarkFailed just
// like Ghostty's closed Benchmark.Error set.
pub fn (self Benchmark) run(mode RunMode) !RunResult {
	if setup_fn := self.vtable.setup_fn {
		setup_fn(self.ptr) or { return error('benchmark failed') }
	}
	defer {
		if teardown_fn := self.vtable.teardown_fn {
			teardown_fn(self.ptr)
		}
	}

	mut signpost := benchmark_signpost_begin(self.ptr)
	defer {
		signpost.end()
	}

	start := time.sys_mono_now()
	mut result := RunResult{}
	for {
		self.vtable.step_fn(self.ptr) or { return error('benchmark failed') }
		result.iterations++

		now := time.sys_mono_now()
		elapsed := u64(now - start)
		done := match mode {
			RunModeOnce { true }
			RunModeDuration { elapsed >= mode.nanoseconds }
		}

		if done {
			result.duration = elapsed
			return result
		}
	}
	panic('unreachable benchmark loop exit')
}

// run_profiled executes the benchmark identically to run() and returns Boehm GC deltas.
pub fn (self Benchmark) run_profiled(mode RunMode) !(RunResult, GcDelta) {
	before := gc_stats_snapshot()
	result := self.run(mode)!
	after := gc_stats_snapshot()
	delta := GcDelta{
		before:          before
		after:           after
		gc_cycles:       if after.gc_no >= before.gc_no { after.gc_no - before.gc_no } else { 0 }
		allocated_bytes: if after.total_bytes >= before.total_bytes {
			after.total_bytes - before.total_bytes
		} else {
			0
		}
		heap_growth:     i64(after.heap_bytes) - i64(before.heap_bytes)
	}
	return result, delta
}
