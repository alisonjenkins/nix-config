# Choosing what to change

Work down this list. An entry near the top usually beats everything below it,
and costs less to maintain.

1. **Delete the work.** Is the result used? Is it computed twice? Is the
   whole row, file or tree loaded to read one field?
2. **Fix the algorithm or data structure.** A loop inside a loop, a linear
   search in a hot path, a sort on every insert, repeated string
   concatenation. Count the calls at real input size before blaming the code
   inside them.
3. **Batch the crossings.** Queries, system calls, network requests, lock
   acquisitions, GPU uploads and foreign-function calls each have a fixed
   cost. One call with 1,000 items beats 1,000 calls.
4. **Cache or precompute.** Only with a bound on size and an argument for
   when an entry goes stale. Cache misses too, if misses are what repeats.
   For an expensive value that may be a little old, serve the old one while
   one worker refreshes it.
5. **Wait less.** Run independent waits at the same time. Replace polling
   with an event: an idle program that redraws or re-checks on a timer can
   burn a third of a core doing nothing.
6. **Allocate less.** Reuse buffers, size containers up front, stream instead
   of collecting. See Zero-copy below and [memory.md](memory.md).
7. **Lay data out for the cache.** See below.
8. **Let the toolchain do it.** Optimised build, link-time optimisation,
   profile-guided optimisation (PGO). Little code change, so try it before
   hand-tuning. The language file has the flags.
9. **Use more cores.** See below.
10. **SIMD, intrinsics, a rewrite in another language.** Last.

## Data layout

- Scanning one or two fields of many large records: store each field in its
  own array (struct of arrays), or split rarely used fields into a second
  struct. This hurts code that looks up whole records at random.
- Contiguous arrays beat linked nodes and pointer-chasing maps for scans. For
  a handful of items, a linear scan often beats a hash map.
- Two threads writing different variables on one cache line slow each other
  down (false sharing). Pad per-thread counters, or keep them local and merge
  at the end.
- Replace a branch with arithmetic only when it is unpredictable, near 50/50.
  A predictable branch is already almost free, and the branchless form has to
  compute both sides.

## Parallelism

- The serial part sets the ceiling. If 20% cannot run in parallel, no number
  of cores gives more than 5x.
- **More threads can be slower.** Sweep the count (1, 2, 4, 8, physical
  cores, all threads) and plot it. One workload took 330 to 490 s on 32
  threads and 16 to 37 s on 4 to 16, with the same output.
- Size pools from the CPU limit of the container, not the host's core count.
  Some native libraries ignore the limit and start one thread per host core,
  so count the threads in the running process.
- Give each task enough work to pay for the hand-off: aim for well over
  10 µs.
- On chips with several L3 caches, threads that share data run best on one of
  them.
- Look for a lock before adding threads. Time spent waiting for it grows with
  each one.

## Graphics and transfers

- Reading from a mapped GPU buffer with the CPU is very slow when the memory
  is write-combined. Copy it to cached memory with a streaming copy or a GPU
  transfer first. One case fell from 73 ms to 8 ms a frame.
- Waiting for a GPU result in the same frame stalls both sides. Read it a
  frame or two later.
- CPU timers around draw calls measure submission, not GPU work. Use GPU
  timer queries.

## Zero-copy

Apply only once a profile shows wide bars in `memcpy`/`alloc`/a constructor,
not as a default style.

- Borrow across a boundary (`&str`/`&[T]`) instead of cloning to satisfy the
  type system; only callers that truly need ownership clone, at their own call
  site. See `programming`'s
  `languages/rust.md`, "prefer borrowed parameters".
- Parse or deserialize into views over the original buffer (a `&str` slice
  into the source, a struct of offsets into a `mmap`'d file), not fresh
  allocations per field, when the source buffer outlives the parsed result.
  The view carries the source's lifetime: the source cannot be freed, mutated,
  or reused while the view is alive.
- Reuse a buffer across iterations instead of allocating per call, in any hot
  loop with bounded/predictable output size.
- Memory-map large files instead of reading them fully into a heap buffer,
  when the access pattern doesn't need the whole file resident.
- Benchmark it. A borrowed/mapped/reused-buffer version can lose to a plain
  copy when it adds indirection or awkward lifetime threading; confirm the win
  (see [measuring.md](measuring.md)).

## SIMD

Reach for it only once profiling has identified a hot, data-parallel,
branch-light scalar loop and a benchmark confirms the scalar version is the
bottleneck at the relevant input size. Highest-cost, least-portable tool
here; use it last.

- Prefer the compiler's auto-vectorizer before hand-writing intrinsics: check
  the generated assembly or vectorization report (`-Rpass=loop-vectorize` for
  LLVM) before assuming intrinsics are needed.
- Prefer a portable abstraction (Rust's `std::simd`, a `wide`/runtime-dispatch
  crate) over target-specific intrinsics. Hand-written per-ISA intrinsics are
  a last resort, gated behind a runtime CPU-feature check
  (`is_x86_feature_detected!` or equivalent) with a scalar fallback; never
  assume the deploy target has AVX2/NEON/etc.
- Use the language's checked/aligned load functions, not a raw pointer cast,
  unless alignment is verified. Unaligned/overlapping SIMD access is UB or
  silently wrong, and passes on one input size/CPU while breaking on another.
- Benchmark the vectorized version against the scalar one on the actual
  target CPU, not a different machine's ISA.
- Document the assumption that made vectorization valid (no aliasing, no
  cross-lane data dependency, the specific ISA feature required) as a comment
  at the site, per `programming`'s "comment why, not what" rule.
- If a simple loop does not vectorise, look for what blocks it: a saturating
  or checked cast, a bounds check, an early exit, possible aliasing, or
  floating-point addition, which the compiler may not reorder.
